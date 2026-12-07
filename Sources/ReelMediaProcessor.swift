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
            return "Could not locate video stream URL for this Reel. Try logging in via the Saved Reels or Creator Browser first."
        case .downloadFailed:
            return "Failed to download Reel video stream."
        case .transcriptionDenied:
            return "Speech recognition permission was denied."
        }
    }
}

final class ReelMediaProcessor {
    private static let igAppID = "936619743392459"
    private static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1"

    func paceBetweenRequests() async {
        let jitterNs = UInt64.random(in: 8_000_000_000...16_000_000_000)
        try? await Task.sleep(nanoseconds: jitterNs)
    }

    func cleanupTempFile(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func extractShortcode(from urlString: String) -> String? {
        let pattern = #"(?:reel|reels|p|tv)/([A-Za-z0-9_-]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           let match = regex.firstMatch(in: urlString, range: NSRange(urlString.startIndex..., in: urlString)),
           let range = Range(match.range(at: 1), in: urlString) {
            return String(urlString[range])
        }
        return nil
    }

    func downloadAndExtract(
        from url: URL,
        cookieHeader: String? = nil,
        prefetchedCaption: String = "",
        prefetchedAuthor: String = "",
        taxonomyDestination: String = "Auto-Detect"
    ) async throws -> ExtractedReelMedia {
        try await processReel(
            urlString: url.absoluteString,
            cookieHeader: cookieHeader,
            prefetchedCaption: prefetchedCaption,
            prefetchedAuthor: prefetchedAuthor,
            taxonomyDestination: taxonomyDestination
        )
    }

    func downloadAndExtract(
        from urlString: String,
        cookieHeader: String? = nil,
        prefetchedCaption: String = "",
        prefetchedAuthor: String = "",
        taxonomyDestination: String = "Auto-Detect"
    ) async throws -> ExtractedReelMedia {
        try await processReel(
            urlString: urlString,
            cookieHeader: cookieHeader,
            prefetchedCaption: prefetchedCaption,
            prefetchedAuthor: prefetchedAuthor,
            taxonomyDestination: taxonomyDestination
        )
    }

    func processReel(
        urlString: String,
        cookieHeader: String? = nil,
        prefetchedCaption: String = "",
        prefetchedAuthor: String = "",
        taxonomyDestination: String = "Auto-Detect"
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

        guard let videoURL = meta.videoURL else {
            throw ReelProcessorError.missingMediaStream
        }

        var videoReq = URLRequest(url: videoURL)
        videoReq.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        videoReq.setValue("https://www.instagram.com/", forHTTPHeaderField: "Referer")

        let (tempFile, _) = try await URLSession.shared.download(for: videoReq)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let mp4URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(shortcode)_\(UUID().uuidString).mp4")
        try FileManager.default.moveItem(at: tempFile, to: mp4URL)

        let transcript = (try? await transcribeAudio(from: mp4URL)) ?? ""
        let frames = await extractKeyframes(from: mp4URL, count: 4, maxWidth: 768)
        let taxonomy = ObsidianVaultWriter().existingTaxonomyPromptString(destination: taxonomyDestination)
        let visualDescription = await SmolVLM2Engine.shared.describeKeyframes(
            frames,
            caption: meta.caption,
            transcript: transcript,
            taxonomyContext: taxonomy
        )

        return ExtractedReelMedia(
            shortcode: shortcode,
            author: meta.author,
            caption: meta.caption,
            permalink: cleanPermalink,
            transcript: transcript,
            visualDescription: visualDescription,
            keyframes: frames,
            tempVideoURL: mp4URL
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
        var resolvedAuthor = fallbackAuthor
        var resolvedCaption = fallbackCaption
        var resolvedVideoURL: URL?

        // Strategy 1: Authenticated Private v1 Media Info API (when WebView cookies exist)
        if let cookieHeader, !cookieHeader.isEmpty, let mediaId = shortcodeToMediaID(shortcode) {
            if let v1 = await fetchViaPrivateMediaInfo(mediaId: mediaId, cookieHeader: cookieHeader) {
                if !v1.author.isEmpty { resolvedAuthor = v1.author }
                if !v1.caption.isEmpty { resolvedCaption = v1.caption }
                if v1.videoURL != nil { resolvedVideoURL = v1.videoURL }
            }
        }

        // Strategy 2: Web GraphQL Polaris Query
        if resolvedVideoURL == nil {
            if let gql = await fetchViaGraphQL(shortcode: shortcode, cookieHeader: cookieHeader) {
                if !gql.author.isEmpty { resolvedAuthor = gql.author }
                if !gql.caption.isEmpty { resolvedCaption = gql.caption }
                if gql.videoURL != nil { resolvedVideoURL = gql.videoURL }
            }
        }

        // Strategy 3: Embed Captioned + Reel Page HTML Fallback
        if resolvedVideoURL == nil {
            let embedURL = URL(string: "https://www.instagram.com/p/\(shortcode)/embed/captioned/")!
            var req = URLRequest(url: embedURL)
            req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
            if let cookieHeader, !cookieHeader.isEmpty {
                req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }

            if let (data, _) = try? await URLSession.shared.data(for: req),
               let html = String(data: data, encoding: .utf8) {
                let extractedAuthor = firstMatch(in: html, pattern: #"class="UsernameText"[^>]*>([^<]+)<"#)
                    ?? firstMatch(in: html, pattern: #""owner"\s*:\s*\{\s*"username"\s*:\s*"([^"]+)""#)
                if let extractedAuthor, !extractedAuthor.isEmpty {
                    resolvedAuthor = extractedAuthor
                }

                let rawCaption = firstMatch(in: html, pattern: #"class="Caption"[^>]*>(.*?)<div class="CaptionComments""#)
                    ?? firstMatch(in: html, pattern: #""caption"\s*:\s*"([^"]+)""#)
                if let rawCaption {
                    let cleaned = stripHTML(rawCaption)
                        .replacingOccurrences(of: resolvedAuthor, with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        resolvedCaption = cleaned
                    }
                }

                var videoURLString = firstMatch(in: html, pattern: #""video_url"\s*:\s*"([^"]+)""#)
                    ?? firstMatch(in: html, pattern: #"<video[^>]+src="([^"]+)""#)

                if videoURLString == nil, let pageURL = URL(string: "https://www.instagram.com/reel/\(shortcode)/") {
                    var pageReq = URLRequest(url: pageURL)
                    pageReq.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
                    if let cookieHeader, !cookieHeader.isEmpty {
                        pageReq.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
                    }
                    if let (pageData, _) = try? await URLSession.shared.data(for: pageReq),
                       let pageHTML = String(data: pageData, encoding: .utf8) {
                        videoURLString = firstMatch(in: pageHTML, pattern: #""video_url"\s*:\s*"([^"]+)""#)
                            ?? firstMatch(in: pageHTML, pattern: #"property="og:video"\s+content="([^"]+)""#)
                    }
                }

                let unescaped = videoURLString?
                    .replacingOccurrences(of: #"\/"#, with: "/")
                    .replacingOccurrences(of: #"\u0026"#, with: "&")
                    .replacingOccurrences(of: "&amp;", with: "&")
                resolvedVideoURL = unescaped.flatMap { URL(string: $0) }
            }
        }

        let finalAuthor = resolvedAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        return ResolvedMetadata(
            author: finalAuthor.isEmpty ? "instagram_creator" : finalAuthor,
            caption: resolvedCaption,
            videoURL: resolvedVideoURL
        )
    }

    private func fetchViaPrivateMediaInfo(mediaId: String, cookieHeader: String) async -> ResolvedMetadata? {
        guard let url = URL(string: "https://www.instagram.com/api/v1/media/\(mediaId)/info/") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.igAppID, forHTTPHeaderField: "X-IG-App-ID")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("https://www.instagram.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        if let csrf = extractCookieValue(name: "csrftoken", from: cookieHeader) {
            req.setValue(csrf, forHTTPHeaderField: "X-CSRFToken")
        }

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]],
              let first = items.first else {
            return nil
        }

        let user = first["user"] as? [String: Any]
        let author = (user?["username"] as? String) ?? ""
        let captionDict = first["caption"] as? [String: Any]
        let caption = (captionDict?["text"] as? String) ?? ""

        let videoVersions = first["video_versions"] as? [[String: Any]]
        let bestVideoStr = videoVersions?.first?["url"] as? String
        return ResolvedMetadata(
            author: author,
            caption: caption,
            videoURL: bestVideoStr.flatMap { URL(string: $0) }
        )
    }

    private func fetchViaGraphQL(shortcode: String, cookieHeader: String?) async -> ResolvedMetadata? {
        guard let url = URL(string: "https://www.instagram.com/graphql/query") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.igAppID, forHTTPHeaderField: "X-IG-App-ID")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("https://www.instagram.com/reel/\(shortcode)/", forHTTPHeaderField: "Referer")
        if let cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            if let csrf = extractCookieValue(name: "csrftoken", from: cookieHeader) {
                req.setValue(csrf, forHTTPHeaderField: "X-CSRFToken")
            }
        }

        let variables = "{\"shortcode\":\"\(shortcode)\"}"
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&="))
        let encodedVars = variables.addingPercentEncoding(withAllowedCharacters: allowed) ?? variables
        req.httpBody = "variables=\(encodedVars)&doc_id=8845758582119845".data(using: .utf8)

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let media = dataObj["xdt_shortcode_media"] as? [String: Any] else {
            return nil
        }

        let owner = media["owner"] as? [String: Any]
        let author = (owner?["username"] as? String) ?? ""
        let captionEdges = ((media["edge_media_to_caption"] as? [String: Any])?["edges"] as? [[String: Any]])
        let caption = ((captionEdges?.first?["node"] as? [String: Any])?["text"] as? String) ?? ""
        let videoStr = media["video_url"] as? String

        return ResolvedMetadata(
            author: author,
            caption: caption,
            videoURL: videoStr.flatMap { URL(string: $0) }
        )
    }

    private func shortcodeToMediaID(_ shortcode: String) -> String? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let clean = String(shortcode.prefix(11))
        var id: UInt64 = 0
        for char in clean {
            guard let idx = alphabet.firstIndex(of: char) else { return nil }
            id = id &* 64 &+ UInt64(idx)
        }
        return id > 0 ? String(id) : nil
    }

    private func extractCookieValue(name: String, from cookieHeader: String) -> String? {
        for part in cookieHeader.components(separatedBy: ";") {
            let pair = part.trimmingCharacters(in: .whitespaces).components(separatedBy: "=")
            if pair.count >= 2 && pair[0] == name {
                return pair.dropFirst().joined(separator: "=")
            }
        }
        return nil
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
