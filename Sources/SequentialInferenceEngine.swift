import Foundation
import MLXVLM
import MLXLMCommon

actor SequentialInferenceEngine {
    private var modelContainer: ModelContainer?
    private let modelId = "mlx-community/SmolVLM2-2.2B-Instruct-mlx"

    func analyze(media: ExtractedReelMedia, sourceURL: URL, destination: DestinationTarget, forcedCreator: String? = nil) async -> AnalyzedReelNote {
        let combinedContext = """
        Caption: \(media.caption)
        Spoken Transcript: \(media.transcript.isEmpty ? "None detected" : media.transcript)
        """

        let chapter = TextbookRouter.classifyChapter(from: combinedContext)
        let creator = forcedCreator ?? media.creatorHandle

        var generatedSummary = media.caption
        var takeaways: [String] = []

        if let container = try? await loadModelIfNeeded() {
            let prompt = """
            Turn this Instagram Reel into a concise technical textbook note.
            Provide:
            1) A 2-sentence core takeaway.
            2) 3 bulleted actionable insights or tools mentioned.
            Context:
            \(combinedContext)
            """
            let session = ChatSession(container)
            if let response = try? await session.respond(to: prompt) {
                let lines = response.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
                generatedSummary = lines.first ?? media.caption
                takeaways = lines.dropFirst().filter { !$0.isEmpty }.prefix(4).map { $0 }
            }
        }

        if takeaways.isEmpty {
            takeaways = [
                "Source Caption: \(media.caption)",
                media.transcript.isEmpty ? "Visual-only Reel (no spoken dialogue transcribed)." : "Transcript: \(media.transcript.prefix(240))..."
            ]
        }

        let cleanTitle = String(media.caption.prefix(64))
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return AnalyzedReelNote(
            title: cleanTitle.isEmpty ? "Reel Insight" : cleanTitle,
            chapterFolder: chapter,
            creatorHandle: creator,
            summary: generatedSummary,
            keyTakeaways: takeaways,
            transcriptExcerpt: media.transcript,
            sourceURL: sourceURL,
            destination: destination
        )
    }

    func unloadModel() {
        modelContainer = nil
    }

    private func loadModelIfNeeded() async throws -> ModelContainer {
        if let existing = modelContainer {
            return existing
        }
        let config = ModelConfiguration(id: modelId)
        let loaded = try await VLMModelFactory.shared.loadContainer(configuration: config)
        self.modelContainer = loaded
        return loaded
    }
}
