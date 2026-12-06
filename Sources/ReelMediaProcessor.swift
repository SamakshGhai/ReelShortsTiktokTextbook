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
    let visualDescription: String

    init(
        tempVideoURL: URL,
        transcript: String,
        caption: String,
        creatorHandle: String?,
        keyframes: [UIImage],
        visualDescription: String = ""
    ) {
        self.tempVideoURL = tempVideoURL
        self.transcript = transcript
        self.caption = caption
        self.creatorHandle = creatorHandle
        self.keyframes = keyframes
        self.visualDescription = visualDescription
    }
}

final class ReelMediaProcessor {
    private let userAgents = [
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1",
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1",
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    ]

    func paceBetweenRequests() async {
        let jitterSeconds = Double.random(in: 8.0...16.0)
        try? await Task.sleep(nanoseconds: UInt64(jitterSeconds * 1_000_000_000))
    }

    func downloadAndExtract(from reelURL: URL, cookieHeader: String? = nil) async throws -> ExtractedReelMedia {
        let embedURL = makeEmbedURL(from: reelURL)
        var html = (try? await fetchHTML(from: embedURL, cookieHeader: cookieHeader)) ?? ""

        if extractVideoURL(from: html) == nil {
            html = (try? await fetchHTML(from: reelURL, cookieHeader: cookieHeader)) ?? html
        }

        let caption = extractMetaContent(in: html, property: "og:description")
            ?? extractRegexFirstMatch(in: html, pattern: #"class="Caption"[^>]*>(.*?)</div>"#, group: 1)?
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "Saved Instagram Reel"

        let handle = extractHandle(from: caption) ?? extractHandle(from: html)
        let videoURLString = extractVideoURL(from: html)

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("reel_\(UUID().uuidString).mp4")

        var transcript = ""
        var frames: [UIImage] = []
        var visualDescription = ""

        if let videoURLString, let directVideoURL = URL(string: videoURLString) {
            let downloadedTemp = try await BackgroundDownloadManager.shared.downloadFile(from: directVideoURL)
            try? FileManager.default.removeItem(at: tempFile)
            try FileManager.default.moveItem(at: downloadedTemp, to: tempFile)

            transcript = (try? await transcribeAudio(from: tempFile)) ?? ""
            frames = await extractKeyframes(from: tempFile, count: 4, maxWidth: 768)
            visualDescription = await SmolVLM2Engine.shared.describeKeyframes(frames)
        } else {
            FileManager.default.createFile(atPath: tempFile.path, contents: Data())
        }

        return ExtractedReelMedia(
            tempVideoURL: tempFile,
            transcript: transcript,
            caption: caption,
            creatorHandle: handle,
            keyframes: frames,
            visualDescription: visualDescription
        )
    }

    func cleanupTempFile(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func fetchHTML(from url: URL, cookieHeader: String?) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue(userAgents.randomElement() ?? userAgents[0], forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let cookieHeader, !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        let (data, _) = try await URLSession.shared.data(for: request)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func makeEmbedURL(from url: URL) -> URL {
        var clean = url.absoluteString.components(separatedBy: "?").first ?? url.absoluteString
        if !clean.hasSuffix("/") { clean += "/" }
        return URL(string: clean + "embed/") ?? url
    }

    private func extractVideoURL(from html: String) -> String? {
        if let ogVideo = extractMetaContent(in: html, property: "og:video") {
            return ogVideo.replacingOccurrences(of: "&amp;", with: "&")
        }
        if let rawMP4 = extractRegexFirstMatch(in: html, pattern: #"https://[^"\\]+\.mp4[^"\\]*"#) {
            return rawMP4
                .replacingOccurrences(of: "\\u0026", with: "&")
                .replacingOccurrences(of: "\\/", with: "/")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
        return nil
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

    private func extractKeyframes(from videoURL: URL, count: Int, maxWidth: CGFloat) async -> [UIImage] {
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth * 2)

        var images: [UIImage] = []
        for i in 0..<count {
            let fraction = Double(i + 1) / Double(count + 1)
            let time = CMTime(seconds: duration.seconds * fraction, preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: time).image {
                images.append(downscale(UIImage(cgImage: cgImage), maxWidth: maxWidth))
            }
        }
        return images
    }

    private func downscale(_ image: UIImage, maxWidth: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > maxWidth, size.width > 0 else { return image }
        let scale = maxWidth / size.width
        let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func extractMetaContent(in html: String, property: String) -> String? {
        let pattern = #"<meta[^>]+property=["']\#(property)["'][^>]+content=["']([^"']+)["']"#
        return extractRegexFirstMatch(in: html, pattern: pattern, group: 1)
    }

    private func extractHandle(from text: String) -> String? {
        extractRegexFirstMatch(in: text, pattern: #"@[A-Za-z0-9._]+"#)
    }

    private func extractRegexFirstMatch(in text: String, pattern: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > group,
              let swiftRange = Range(match.range(at: group), in: text) else { return nil }
        return String(text[swiftRange])
    }
}
