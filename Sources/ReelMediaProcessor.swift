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

    private struct ResolvedMetadata
