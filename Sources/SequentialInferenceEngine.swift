import Foundation
import Vision
import UIKit

struct ReelSynthesis {
    let media: ExtractedReelMedia
    let title: String
    let creator: String
    let onScreenText: String
    let keyTakeaways: [String]
    let sourceURL: URL
    let destination: DestinationTarget
}

final class SequentialInferenceEngine {

    func analyze(
        media: ExtractedReelMedia,
        sourceURL: URL,
        destination: DestinationTarget,
        forcedCreator: String? = nil
    ) async -> ReelSynthesis {
        let onScreenText = extractOnScreenText(from: media.keyframes)
        let creator = forcedCreator ?? media.creatorHandle

        let cleanVisuals = media.visualDescription
            .components(separatedBy: CharacterSet.newlines)
            .filter {
                let up = $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                return !up.hasPrefix("CATEGORY:") && !up.hasPrefix("SUBCATEGORY:")
            }
            .joined(separator: "\n")
            .replacingOccurrences(of: "VISUALS:", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let title = deriveTitle(
            caption: media.caption,
            transcript: media.transcript,
            onScreenText: onScreenText,
            visuals: cleanVisuals,
            shortcode: media.shortcode
        )

        let combined = [media.caption, media.transcript, onScreenText, cleanVisuals].joined(separator: ". ")
        let sentences = combined
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 24 && $0.count <= 220 }

        let unique = Array(NSOrderedSet(array: sentences)).compactMap { $0 as? String }
        let takeaways = unique.isEmpty
            ? ["Captured from Instagram Reel (@\(creator)) for reference."]
            : Array(unique.prefix(4))

        return ReelSynthesis(
            media: media,
            title: title,
            creator: creator,
            onScreenText: onScreenText,
            keyTakeaways: takeaways,
            sourceURL: sourceURL,
            destination: destination
        )
    }

    func unloadModel() async {
        // SmolVLM2Engine allocates and frees its Metal context per inference batch
    }

    private func extractOnScreenText(from images: [UIImage]) -> String {
        var collected: [String] = []
        for image in images.prefix(4) {
            guard let cgImage = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            let strings = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            collected.append(contentsOf: strings)
        }
        let unique = Array(NSOrderedSet(array: collected)).compactMap { $0 as? String }
        return unique.joined(separator: "\n")
    }

    private func deriveTitle(
        caption: String,
        transcript: String,
        onScreenText: String,
        visuals: String,
        shortcode: String
    ) -> String {
        let rawTitle = onScreenText.components(separatedBy: CharacterSet.newlines).first(where: { $0.count > 6 })
            ?? caption.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).first(where: { $0.trimmingCharacters(in: .whitespaces).count > 6 })
            ?? transcript.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).first(where: { $0.trimmingCharacters(in: .whitespaces).count > 6 })
            ?? visuals.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).first(where: { $0.trimmingCharacters(in: .whitespaces).count > 6 })
            ?? "Instagram Reel \(shortcode)"

        let words = rawTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
            .prefix(10)
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? "Instagram Reel \(shortcode)" : joined
    }
}
