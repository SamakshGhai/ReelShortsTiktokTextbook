import Foundation
import AVFoundation
import Speech
import UIKit

struct ExtractedReelMedia {
    let tempVideoURL: URL
    let transcript: String
    let caption: String
    let creatorHandle: String?
    let keyframes: [UIImage]
}

final class ReelMediaProcessor {
    private let sessionCookie: String

    init(sessionCookie: String = "") {
        self.sessionCookie = sessionCookie.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func downloadAndExtract(from reelURL: URL) async throws -> ExtractedReelMedia {
        var request = URLRequest(url: reelURL)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        if !sessionCookie.isEmpty {
            request.setValue("sessionid=\(sessionCookie);", forHTTPHeaderField: "Cookie")
        }

        let (htmlData, _) = try await URLSession.shared.data(for: request)
        let html = String(data: htmlData, encoding: .utf8) ?? ""

        let caption = extractMetaContent(in: html, property: "og:description") ?? "Saved Instagram Reel"
        let handle = extractHandle(from: caption)
        let videoURLString = extractMetaContent(in: html, property: "og:video")
            ?? extractRegexFirstMatch(in: html, pattern: #"https://[^"\\]+\.mp4[^"\\]*"#)?
                .replacingOccurrences(of: "\\u0026", with: "&")
                .replacingOccurrences(of: "\\/", with: "/")

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("reel_\(UUID().uuidString).mp4")

        var transcript = ""
        var frames: [UIImage] = []

        if let videoURLString, let directVideoURL = URL(string: videoURLString) {
            let (downloadedTemp, _) = try await URLSession.shared.download(from: directVideoURL)
            try? FileManager.default.removeItem(at: tempFile)
            try FileManager.default.moveItem(at: downloadedTemp, to: tempFile)

            transcript = (try? await transcribeAudio(from: tempFile)) ?? ""
            frames = await extractKeyframes(from: tempFile, count: 4)
        } else {
            FileManager.default.createFile(atPath: tempFile.path, contents: Data())
        }

        return ExtractedReelMedia(
            tempVideoURL: tempFile,
            transcript: transcript,
            caption: caption,
            creatorHandle: handle,
            keyframes: frames
        )
    }

    func cleanupTempFile(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func transcribeAudio(from videoURL: URL) async throws -> String {
        let authStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard authStatus == .authorized, let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            return ""
        }

        let request = SFSpeechURLRecognitionRequest(url: videoURL)
        request.requiresOnDeviceRecognition = true

        return try await withCheckedThrowingContinuation { continuation in
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let result, result.isFinal {
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }

    private func extractKeyframes(from videoURL: URL, count: Int) async -> [UIImage] {
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true

        var images: [UIImage] = []
        for i in 0..<count {
            let fraction = Double(i + 1) / Double(count + 1)
            let time = CMTime(seconds: duration.seconds * fraction, preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: time).image {
                images.append(UIImage(cgImage: cgImage))
            }
        }
        return images
    }

    private func extractMetaContent(in html: String, property: String) -> String? {
        let pattern = #"<meta[^>]+property=["']\#(property)["'][^>]+content=["']([^"']+)["']"#
        return extractRegexFirstMatch(in: html, pattern: pattern, group: 1)
    }

    private func extractHandle(from text: String) -> String? {
        extractRegexFirstMatch(in: text, pattern: #"@[A-Za-z0-9._]+"#)
    }

    private func extractRegexFirstMatch(in text: String, pattern: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > group,
              let swiftRange = Range(match.range(at: group), in: text) else { return nil }
        return String(text[swiftRange])
    }
}
