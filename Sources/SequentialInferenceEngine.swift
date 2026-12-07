import Foundation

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
        let creator = forcedCreator ?? media.creatorHandle

        // Strip structured routing headers so only clean SmolVLM2-2.2B visual/text analysis remains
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
            visuals: cleanVisuals,
            shortcode: media.shortcode
        )

        let combined = [media.caption, media.transcript, cleanVisuals].joined(separator: ". ")
        let sentences = combined
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 24 && $0.count <= 220 }

        let unique = Array(NSOrderedSet(array: sentences)).compactMap { $0 as? String }
        let takeaways = unique.isEmpty
            ? ["Captured from Instagram Reel (@\(creator)) via SmolVLM2-2.2B."]
            : Array(unique.prefix(4))

        return ReelSynthesis(
            media: media,
            title: title,
            creator: creator,
            onScreenText: "",
            keyTakeaways: takeaways,
            sourceURL: sourceURL,
            destination: destination
        )
    }

    func unloadModel() async {
        // SmolVLM2Engine allocates and frees its Metal context per inference batch
    }

    private func deriveTitle(
        caption: String,
        transcript: String,
        visuals: String,
        shortcode: String
    ) -> String {
        let rawTitle = caption.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).first(where: { $0.trimmingCharacters(in: .whitespaces).count > 6 })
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
