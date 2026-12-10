import Foundation
import AVFoundation
import Speech
import Vision
import UIKit
import WebKit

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
        var activeCookies = cookieHeader
        if activeCookies == nil || activeCookies?.isEmpty == true {
            let stored = await WebViewReelHook.sharedInstagramCookieHeader()
            if !stored.isEmpty {
                activeCookies = stored
            }
        }

        let meta = try await resolveInstagramMetadata(
            shortcode: shortcode,
            cookieHeader: activeCookies,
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

        // 8 timestamped keyframes @ 1024px gives full chronological step visibility
        let timedFrames = await extractTimedKeyframes(from: mp4URL, count: 8, maxWidth: 1024)
        let onScreenText = await extractTimestampedOCR(from: timedFrames)
        let imagesOnly = timedFrames.map(\.image)

        let taxonomy = ObsidianVaultWriter().existingTaxonomyPromptString(destination: taxonomyDestination)
        let rawVLMOutput = await SmolVLM2Engine.shared.describeKeyframes(
            imagesOnly,
            caption: meta.caption,
            transcript: transcript,
            onScreenText: onScreenText,
            taxonomyContext: taxonomy
        )

        var combinedVisuals = rawVLMOutput
        if !onScreenText.isEmpty {
            combinedVisuals += "\n\n### On-Screen Text Timeline (OCR)\n\(onScreenText)"
        }

        return ExtractedReelMedia(
            shortcode: shortcode,
            author: meta.author,
            caption: meta.caption,
            permalink: cleanPermalink,
            transcript: transcript,
            visualDescription: combinedVisuals,
            keyframes: imagesOnly,
            tempVideoURL: mp4URL
        )
    }

    private struct TimedFrame {
        let timestampSeconds: Double
        let image: UIImage
    }

    private func extractTimestampedOCR(from frames: [TimedFrame]) async -> String {
        guard !frames.isEmpty else { return "" }
        return await Task.detached(priority: .userInitiated) {
            var timelineBlocks: [String] = []
            var previousNormalized = ""

            for frame in frames {
                guard let cgImage = frame.image.cgImage else { continue }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try? handler.perform([request])

                let observations = request.results ?? []
                var frameLines: [String] = []
                for obs in observations {
                    guard let candidate = obs.topCandidates(1).first,
                          candidate.confidence >= 0.42 else { continue }
                    let cleaned = candidate.string
                        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleaned.count >= 2 {
                        frameLines.append(cleaned)
                    }
                }

                guard !frameLines.isEmpty else { continue }
                let joinedFrame = frameLines.joined(separator: " | ")
                let normalized = joinedFrame.lowercased()

                // Skip duplicate consecutive static slides while keeping every change in numbers/steps
                if normalized == previousNormalized { continue }
                previousNormalized = normalized

                let mins = Int(frame.timestampSeconds) / 60
                let secs = Int(frame.timestampSeconds) % 60
                let stamp = String(format: "[%02d:%02d]", mins, secs)
                timelineBlocks.append("\(stamp) \(joinedFrame)")
            }

            return timelineBlocks.joined(separator: "\n")
        }.value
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

        if let cookieHeader, !cookieHeader.isEmpty, let mediaId = shortcodeToMediaID(shortcode) {
            if let v1 = await fetchViaPrivateMediaInfo(mediaId: mediaId, cookieHeader: cookieHeader) {
                if !v1.author.isEmpty { resolvedAuthor = v1.author }
                if !v1.caption.isEmpty { resolvedCaption = v1.caption }
                if v1.videoURL != nil { resolvedVideoURL = v1.videoURL }
            }
        }

        if resolvedVideoURL == nil {
            if let gql = await fetchViaGraphQL(shortcode: shortcode, cookieHeader: cookieHeader) {
                if !gql.author.isEmpty { resolvedAuthor = gql.author }
                if !gql.caption.isEmpty { resolvedCaption = gql.caption }
                if gql.videoURL != nil { resolvedVideoURL = gql.videoURL }
            }
        }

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

        if resolvedVideoURL == nil {
            let hook = await WebViewReelHook()
            if let extracted = try? await hook.extract(shortcode: shortcode) {
                resolvedVideoURL = extracted.videoURL
                if resolvedAuthor.isEmpty && !extracted.author.isEmpty {
                    resolvedAuthor = extracted.author
                }
                if resolvedCaption.isEmpty && !extracted.caption.isEmpty {
                    resolvedCaption = extracted.caption
                }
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
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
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
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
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

    private func extractTimedKeyframes(from videoURL: URL, count: Int, maxWidth: CGFloat) async -> [TimedFrame] {
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let totalSeconds = CMTimeGetSeconds(duration)
        guard totalSeconds.isFinite && totalSeconds > 0.2 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        var frames: [TimedFrame] = []
        for i in 0..<count {
            let fraction = (Double(i) + 0.5) / Double(count)
            let stamp = totalSeconds * fraction
            let time = CMTime(seconds: stamp, preferredTimescale: 600)
            if let (cgImage, _) = try? await generator.image(at: time) {
                frames.append(TimedFrame(timestampSeconds: stamp, image: UIImage(cgImage: cgImage)))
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
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Authenticated WKWebView Fallback Extractor

@MainActor
private final class WebViewReelHook: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    struct ResultPayload {
        let videoURL: URL
        let caption: String
        let author: String
    }

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<ResultPayload, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var capturedVideoURL: URL?
    private var capturedCaption: String = ""
    private var capturedAuthor: String = ""

    static func sharedInstagramCookieHeader() async -> String {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        return cookies
            .filter { $0.domain.contains("instagram.com") }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    func extract(shortcode: String, timeoutSeconds: TimeInterval = 18) async throws -> ResultPayload {
        guard let url = URL(string: "https://www.instagram.com/reel/\(shortcode)/") else {
            throw ReelProcessorError.invalidInstagramURL
        }

        cleanup()
        capturedVideoURL = nil
        capturedCaption = ""
        capturedAuthor = ""

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation

            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = .all

            let contentController = WKUserContentController()
            contentController.add(self, name: "reelStreamHook")

            let hookScript = WKUserScript(
                source: Self.interceptorJS,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            contentController.addUserScript(hookScript)
            config.userContentController = contentController

            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            wv.navigationDelegate = self
            wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1"
            self.webView = wv

            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                await self?.handleTimeout()
            }

            wv.load(URLRequest(url: url))
        }
    }

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "reelStreamHook",
              let body = message.body as? [String: Any] else { return }
        Task { @MainActor [weak self] in
            self?.handleHookPayload(body)
        }
    }

    private func handleHookPayload(_ body: [String: Any]) {
        if let caption = body["caption"] as? String, !caption.isEmpty, capturedCaption.isEmpty {
            capturedCaption = caption
        }
        if let author = body["author"] as? String, !author.isEmpty, capturedAuthor.isEmpty {
            capturedAuthor = author
        }
        if let urlString = body["videoURL"] as? String,
           let url = URL(string: urlString),
           !urlString.hasPrefix("blob:") {
            capturedVideoURL = url
            finish(with: .success(ResultPayload(
                videoURL: url,
                caption: capturedCaption,
                author: capturedAuthor
            )))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let currentURL = webView.url?.absoluteString, currentURL.contains("/accounts/login") {
            finish(with: .failure(ReelProcessorError.missingMediaStream))
            return
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, self.continuation != nil else { return }
            _ = try? await webView.evaluateJavaScript("if (window.__scanReelDOM) { window.__scanReelDOM(); }")
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    private func handleTimeout() {
        if let videoURL = capturedVideoURL {
            finish(with: .success(ResultPayload(
                videoURL: videoURL,
                caption: capturedCaption,
                author: capturedAuthor
            )))
        } else {
            finish(with: .failure(ReelProcessorError.missingMediaStream))
        }
    }

    private func finish(with result: Result<ResultPayload, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        cleanup()
        continuation.resume(with: result)
    }

    private func cleanup() {
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "reelStreamHook")
        webView?.navigationDelegate = nil
        webView = nil
    }

    private static let interceptorJS = """
    (function() {
        if (window.__reelHookInstalled) return;
        window.__reelHookInstalled = true;

        function postResult(videoURL, caption, author) {
            if (!videoURL || videoURL.startsWith('blob:')) return;
            try {
                window.webkit.messageHandlers.reelStreamHook.postMessage({
                    videoURL: videoURL.replace(/\\\\u0026/g, '&').replace(/\\\\\\//g, '/'),
                    caption: caption || '',
                    author: author || ''
                });
            } catch (e) {}
        }

        function scanObject(obj, depth) {
            if (!obj || typeof obj !== 'object' || depth > 14) return null;
            if (Array.isArray(obj.video_versions) && obj.video_versions.length > 0) {
                const best = obj.video_versions[0];
                if (best && typeof best.url === 'string') {
                    const cap = obj.caption && typeof obj.caption.text === 'string' ? obj.caption.text : '';
                    const usr = obj.user && typeof obj.user.username === 'string' ? obj.user.username : '';
                    return { videoURL: best.url, caption: cap, author: usr };
                }
            }
            if (typeof obj.video_url === 'string' && obj.video_url.includes('.mp4')) {
                const usr = obj.owner && typeof obj.owner.username === 'string' ? obj.owner.username : '';
                return { videoURL: obj.video_url, caption: '', author: usr };
            }
            if (Array.isArray(obj)) {
                for (let i = 0; i < obj.length; i++) {
                    const found = scanObject(obj[i], depth + 1);
                    if (found) return found;
                }
            } else {
                for (const key of Object.keys(obj)) {
                    const found = scanObject(obj[key], depth + 1);
                    if (found) return found;
                }
            }
            return null;
        }

        function inspectText(text) {
            if (!text || (!text.includes('video_versions') && !text.includes('video_url'))) return;
            try {
                const parsed = JSON.parse(text);
                const found = scanObject(parsed, 0);
                if (found) postResult(found.videoURL, found.caption, found.author);
            } catch (e) {
                const match = text.match(/"url"\\s*:\\s*"(https:[^"]+\\.mp4[^"]*)"/);
                if (match && match[1]) postResult(match[1], '', '');
            }
        }

        const origFetch = window.fetch;
        window.fetch = async function(...args) {
            const response = await origFetch.apply(this, args);
            try {
                const clone = response.clone();
                clone.text().then(inspectText).catch(() => {});
            } catch (e) {}
            return response;
        };

        const origOpen = XMLHttpRequest.prototype.open;
        const origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
            this.__hookURL = url;
            return origOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function() {
            this.addEventListener('load', function() {
                try {
                    if (typeof this.responseText === 'string') inspectText(this.responseText);
                } catch (e) {}
            });
            return origSend.apply(this, arguments);
        };

        window.__scanReelDOM = function() {
            const scripts = document.querySelectorAll('script[type="application/json"]');
            for (const s of scripts) {
                inspectText(s.textContent);
            }
            const ogVideo = document.querySelector('meta[property="og:video"]');
            if (ogVideo && ogVideo.content) postResult(ogVideo.content, '', '');
            const videoEl = document.querySelector('video');
            if (videoEl && videoEl.src && !videoEl.src.startsWith('blob:')) postResult(videoEl.src, '', '');
        };
    })();
    """
}
