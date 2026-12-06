import Foundation
import AVFoundation
import Speech
import UIKit

struct ExtractedReelMedia {
    let shortcode: String
    let author: String
    let caption: String
    let permalink: String
    let transcript: String
    let visualDescription: String
    let keyframes: [UIImage]
    let tempVideoURL: URL?

    var creatorHandle: String { author }
}

enum ReelProcessorError: LocalizedError {
    case invalidInstagramURL
    case missingMediaStream
    case downloadFailed
    case transcriptionDenied

    var errorDescription: String? {
        switch self {
        case .invalidInstagramURL:
            return "Could not extract an Instagram Reel or Post shortcode from the provided URL."
        case .missingMediaStream:
            return "Could not locate video stream URL for this Reel. Try logging in via the Saved Reels Browser first."
        case .downloadFailed:
            return "Failed to download Reel video stream."
        case .transcriptionDenied:
            return "Speech recognition permission was denied."
        }
    }
}

final class ReelMediaProcessor {

    func paceBetweenRequests() async {
        let jitterNs = UInt64.random(in: 8_000_000_000...16_000_000_000)
        try? await Task.sleep(nanoseconds: jitterNs)
    }

    func cleanupTempFile(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func extractShortcode(from urlString: String) -> String? {
        let patterns = [
            #"(?:reel|reels|p|tv)/([A-Za-z0-9_-]+)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: urlString, range: NSRange(urlString.startIndex..., in: urlString)),
               let range = Range(match.range(at: 1), in: urlString) {
                return String(urlString[range])
            }
        }
        return nil
    }

    func downloadAndExtract(
        from url: URL,
        cookieHeader: String? = nil,
        prefetchedCaption: String = "",
        prefetchedAuthor: String = ""
    ) async throws -> ExtractedReelMedia {
        try await processReel(
            urlString: url.absoluteString,
            cookieHeader: cookieHeader,
            prefetchedCaption: prefetchedCaption,
            prefetchedAuthor: prefetchedAuthor
        )
    }

    func downloadAndExtract(
        from urlString: String,
        cookieHeader: String? = nil,
        prefetchedCaption: String = "",
        prefetchedAuthor: String = ""
    ) async throws -> ExtractedReelMedia {
        try await processReel(
            urlString: urlString,
            cookieHeader: cookieHeader,
            prefetchedCaption: prefetchedCaption,
            prefetchedAuthor: prefetchedAuthor
        )
    }

    func processReel(
        urlString: String,
        cookieHeader: String? = nil,
        prefetchedCaption: String = "",
        prefetchedAuthor: String = ""
    ) async throws -> ExtractedReelMedia {
        guard let shortcode = extractShortcode(from: urlString) else {
            throw ReelProcessorError.invalidInstagramURL
        }
        let cleanPermalink = "https://www.instagram.com/reel/\(shortcode)/"

        let meta = try await resolveInstagramMetadata(
            shortcode: shortcode,
            cookieHeader: cookieHeader,
            fallbackAuthor: prefetchedAuthor,
            fallbackCaption: prefetchedCaption
        )

        var transcript = ""
        var visualDescription = ""
        var frames: [UIImage] = []
        var savedTempURL: URL?

        if let videoURL = meta.videoURL {
            let (tempFile, _) = try await URLSession.shared.download(from: videoURL)
            defer { try? FileManager.default.removeItem(at: tempFile) }

            let mp4URL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(shortcode)_\(UUID().uuidString).mp4")
            try FileManager.default.moveItem(at: tempFile, to: mp4URL)
            savedTempURL = mp4URL

            transcript = (try? await transcribeAudio(from: mp4URL)) ?? ""
            frames = await extractKeyframes(from: mp4URL, count: 4, maxWidth: 768)
            let taxonomy = ObsidianVaultWriter().existingTaxonomyPromptString()
            visualDescription = await SmolVLM2Engine.shared.describeKeyframes(
                frames,
                caption: meta.caption,
                transcript: transcript,
                taxonomyContext: taxonomy
            )
        } else {
            throw ReelProcessorError.missingMediaStream
        }

        return ExtractedReelMedia(
            shortcode: shortcode,
            author: meta.author,
            caption: meta.caption,
            permalink: cleanPermalink,
            transcript: transcript,
            visualDescription: visualDescription,
            keyframes: frames,
            tempVideoURL: savedTempURL
        )
    }

    private struct ResolvedMetadata {
        let author: String
        let caption: String
        let videoURL: URL?
    }

    private func resolveInstagramMetadata(
        shortcode: String,
        cookieHeader: String?,
        fallbackAuthor: String,
        fallbackCaption: String
    ) async throws -> ResolvedMetadata {
        let embedURL = URL(string: "https://www.instagram.com/p/\(shortcode)/embed/captioned/")!
        var req = URLRequest(url: embedURL)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        if let cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, _) = try await URLSession.shared.data(for: req)
        let html = String(data: data, encoding: .utf8) ?? ""

        let extractedAuthor = firstMatch(in: html, pattern: #"class="UsernameText"[^>]*>([^<]+)<"#)
            ?? firstMatch(in: html, pattern: #""owner"\s*:\s*\{\s*"username"\s*:\s*"([^"]+)""#)
            ?? (fallbackAuthor.isEmpty ? "instagram_creator" : fallbackAuthor)

        let rawCaption = firstMatch(in: html, pattern: #"class="Caption"[^>]*>(.*?)<div class="CaptionComments""#)
            ?? firstMatch(in: html, pattern: #""caption"\s*:\s*"([^"]+)""#)
            ?? fallbackCaption

        let cleanCaption = stripHTML(rawCaption)
            .replacingOccurrences(of: extractedAuthor, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var videoURLString = firstMatch(in: html, pattern: #""video_url"\s*:\s*"([^"]+)""#)
            ?? firstMatch(in: html, pattern: #"<video[^>]+src="([^"]+)""#)

        if videoURLString == nil {
            let pageURL = URL(string: "https://www.instagram.com/reel/\(shortcode)/")!
            var pageReq = URLRequest(url: pageURL)
            pageReq.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            if let cookieHeader, !cookieHeader.isEmpty {
                pageReq.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
            if let (pageData, _) = try? await URLSession.shared.data(for: pageReq),
               let pageHTML = String(data: pageData, encoding: .utf8) {
                videoURLString = firstMatch(in: pageHTML, pattern: #""video_url"\s*:\s*"([^"]+)""#)
                    ?? firstMatch(in: pageHTML, pattern: #"property="og:video"\s+content="([^"]+)""#)
            }
        }

        let unescapedVideo = videoURLString?
            .replacingOccurrences(of: #"\/"#, with: "/")
            .replacingOccurrences(of: #"\u0026"#, with: "&")
            .replacingOccurrences(of: "&amp;", with: "&")

        return ResolvedMetadata(
            author: extractedAuthor.trimmingCharacters(in: .whitespacesAndNewlines),
            caption: cleanCaption.isEmpty ? fallbackCaption : cleanCaption,
            videoURL: unescapedVideo.flatMap { URL(string: $0) }
        )
    }

    private func transcribeAudio(from videoURL: URL) async throws -> String {
        let authStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard authStatus == .authorized else {
            throw ReelProcessorError.transcriptionDenied
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            return ""
        }

        let request = SFSpeechURLRecognitionRequest(url: videoURL)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        return try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            recognizer.recognitionTask(with: request) { result, error in
                if didResume { return }
                if let error {
                    didResume = true
                    continuation.resume(throwing: error)
                    return
                }
                if let result, result.isFinal {
                    didResume = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }

    private func extractKeyframes(from videoURL: URL, count: Int, maxWidth: CGFloat) async -> [UIImage] {
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let totalSeconds = CMTimeGetSeconds(duration)
        guard totalSeconds.isFinite && totalSeconds > 0.2 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)

        var frames: [UIImage] = []
        for i in 0..<count {
            let fraction = (Double(i) + 0.5) / Double(count)
            let time = CMTime(seconds: totalSeconds * fraction, preferredTimescale: 600)
            if let (cgImage, _) = try? await generator.image(at: time) {
                frames.append(UIImage(cgImage: cgImage))
            }
        }
        return frames
    }

    private func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    private func stripHTML(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
