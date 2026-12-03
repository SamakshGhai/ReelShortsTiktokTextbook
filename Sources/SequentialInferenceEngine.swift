import Foundation
import UIKit
import Vision
import NaturalLanguage

actor SequentialInferenceEngine {
    func analyze(
        media: ExtractedReelMedia,
        sourceURL: URL,
        destination: DestinationTarget,
        forcedCreator: String? = nil
    ) async -> AnalyzedReelNote {
        let onScreenText = extractOnScreenText(from: media.keyframes)

        let combinedContext = """
        Caption: \(media.caption)
        Spoken Transcript: \(media.transcript.isEmpty ? "None" : media.transcript)
        On-Screen Text: \(onScreenText.isEmpty ? "None" : onScreenText)
        """

        let chapter = TextbookRouter.classifyChapter(from: combinedContext)
        let creator = forcedCreator ?? media.creatorHandle

        let sourceNarrative = [media.transcript, onScreenText, media.caption]
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? media.caption
        let summary = extractTopSentences(from: sourceNarrative, maxSentences: 2)

        var takeaways: [String] = []
        if !onScreenText.isEmpty {
            takeaways.append("**On-Screen Visuals:** \(onScreenText.prefix(280))")
        }
        if !media.transcript.isEmpty {
            takeaways.append("**Spoken Audio:** \(media.transcript.prefix(280))")
        }
        if !media.caption.isEmpty && media.caption != "Saved Instagram Reel" {
            takeaways.append("**Caption Context:** \(media.caption.prefix(240))")
        }
        if takeaways.isEmpty {
            takeaways.append("Saved Reel reference (no spoken audio or on-screen text detected).")
        }

        let rawTitle = onScreenText.components(separatedBy: .newlines).first(where: { $0.count > 6 })
            ?? media.caption
        let cleanTitle = String(rawTitle.prefix(64))
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return AnalyzedReelNote(
            title: cleanTitle.isEmpty ? "Reel Insight" : cleanTitle,
            chapterFolder: chapter,
            creatorHandle: creator,
            summary: summary.isEmpty ? media.caption : summary,
            keyTakeaways: takeaways,
            transcriptExcerpt: media.transcript,
            sourceURL: sourceURL,
            destination: destination
        )
    }

    func unloadModel() {
        // Vision and NaturalLanguage release resources automatically after each Reel.
    }

    private func extractOnScreenText(from images: [UIImage]) -> String {
        var seenLines = Set<String>()
        var orderedLines: [String] = []

        for image in images {
            guard let cgImage = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])

            let observations = request.results ?? []
            for obs in observations {
                guard let line = obs.topCandidates(1).first?.string
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      line.count > 2,
                      !seenLines.contains(line) else { continue }
                seenLines.insert(line)
                orderedLines.append(line)
            }
        }
        return orderedLines.joined(separator: " • ")
    }

    private func extractTopSentences(from text: String, maxSentences: Int) -> String {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [String] = []

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty {
                sentences.append(sentence)
            }
            return sentences.count < maxSentences
        }
        return sentences.joined(separator: " ")
    }
}
