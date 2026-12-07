import Foundation
import NaturalLanguage

enum VaultWriterError: LocalizedError {
    case vaultNotConfigured
    case vaultAccessDenied

    var errorDescription: String? {
        switch self {
        case .vaultNotConfigured:
            return "Obsidian Vault folder not linked yet. Open the ReelTextbook app and tap 'Link Obsidian Vault Folder'."
        case .vaultAccessDenied:
            return "Lost permission to access the Obsidian Vault folder. Please re-link it in the app."
        }
    }
}

final class ObsidianVaultWriter {
    static let defaultTextbookName = "MyInstagramSaves-Textbook"
    private let bookmarkKey = "obsidian_vault_bookmark"

    private struct SeedSubcategory {
        let name: String
        let signals: [String]
    }

    private struct SeedChapter {
        let chapter: String
        let subcategories: [SeedSubcategory]
    }

    private static let seedChapters: [SeedChapter] = [
        SeedChapter(
            chapter: "01 - AI Models & Foundation Labs",
            subcategories: [
                SeedSubcategory(name: "LLMs & Reasoning Models", signals: ["llm", "gpt", "claude", "gemini", "llama", "qwen", "deepseek", "mistral", "reasoning", "context window", "tokens", "benchmark"]),
                SeedSubcategory(name: "Vision, Video & Multimodal Models", signals: ["vlm", "smolvlm", "diffusion", "sora", "runway", "kling", "comfyui", "whisper", "tts", "voice cloning", "multimodal"])
            ]
        ),
        SeedChapter(
            chapter: "02 - AI Agents & Automation Workflows",
            subcategories: [
                SeedSubcategory(name: "Autonomous Agents & MCP", signals: ["agent", "agentic", "mcp", "model context protocol", "tool calling", "multi-agent", "crewai", "autogen", "langgraph", "openclaw"]),
                SeedSubcategory(name: "Workflow Automation & No-Code", signals: ["n8n", "make.com", "zapier", "webhook", "automation pipeline", "cron", "workflow"])
            ]
        ),
        SeedChapter(
            chapter: "03 - Coding, DevTools & Engineering",
            subcategories: [
                SeedSubcategory(name: "AI IDEs & Coding Assistants", signals: ["cursor", "windsurf", "claude code", "copilot", "cline", "aider", "vibe coding", "xcode", "swiftui"]),
                SeedSubcategory(name: "Backend, APIs & System Architecture", signals: ["python", "typescript", "rust", "docker", "kubernetes", "postgres", "redis", "graphql", "rest api", "github"])
            ]
        ),
        SeedChapter(
            chapter: "04 - RAG, Memory & Knowledge Systems",
            subcategories: [
                SeedSubcategory(name: "Vector Databases & Retrieval", signals: ["rag", "retrieval augmented", "vector database", "embeddings", "qdrant", "pinecone", "chromadb", "pgvector", "reranker"]),
                SeedSubcategory(name: "Personal Knowledge & Obsidian", signals: ["obsidian", "second brain", "knowledge graph", "markdown", "pkm", "note-taking", "backlinks"])
            ]
        ),
        SeedChapter(
            chapter: "05 - Prompt Engineering & Evaluation",
            subcategories: [
                SeedSubcategory(name: "Prompt Patterns & Structured Outputs", signals: ["system prompt", "chain of thought", "few-shot", "json schema", "structured output", "prompting"]),
                SeedSubcategory(name: "Evals, Fine-Tuning & RL", signals: ["fine-tuning", "lora", "qlora", "rlhf", "grpo", "dpo", "dataset", "evals", "hallucination"])
            ]
        ),
        SeedChapter(
            chapter: "06 - Hardware & Local Inference",
            subcategories: [
                SeedSubcategory(name: "Local Runtimes (Ollama, vLLM, llama.cpp)", signals: ["ollama", "llama.cpp", "vllm", "gguf", "mlx", "lm studio", "quantization", "local inference", "on-device"]),
                SeedSubcategory(name: "GPUs, Unified Memory & Edge", signals: ["nvidia", "rtx", "h100", "b200", "apple silicon", "m4 max", "unified memory", "vram", "cuda", "metal"])
            ]
        ),
        SeedChapter(
            chapter: "07 - Cybersecurity & Privacy",
            subcategories: [
                SeedSubcategory(name: "AppSec, Pentesting & Red Teaming", signals: ["cybersecurity", "vulnerability", "exploit", "pentest", "zero-day", "malware", "phishing", "firewall", "encryption"])
            ]
        ),
        SeedChapter(
            chapter: "08 - Business, Startups & Growth",
            subcategories: [
                SeedSubcategory(name: "SaaS, Marketing & Monetization", signals: ["startup", "saas", "mrr", "arr", "revenue", "funnel", "conversion", "copywriting", "founder", "venture capital"])
            ]
        ),
        SeedChapter(
            chapter: "09 - Health, Fitness & Lifestyle",
            subcategories: [
                SeedSubcategory(name: "Strength Training & Workouts", signals: ["gym", "workout", "lifting weights", "cable machine", "hypertrophy", "biceps", "triceps", "chest", "squat", "deadlift", "bench press", "cardio", "muscle", "fitness"]),
                SeedSubcategory(name: "Nutrition, Sleep & Longevity", signals: ["protein", "creatine", "calories", "macros", "sleep", "circadian", "supplement", "longevity", "vo2 max"])
            ]
        )
    ]

    func saveVaultBookmark(url: URL) throws {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }

        let data = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    func resolveVaultURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        if isStale {
            try? saveVaultBookmark(url: url)
        }
        return url
    }

    func existingTaxonomyPromptString(destination: String = "Auto-Detect") -> String {
        guard let vaultRoot = resolveVaultURL() else { return "" }
        let didStart = vaultRoot.startAccessingSecurityScopedResource()
        defer { if didStart { vaultRoot.stopAccessingSecurityScopedResource() } }

        let prefix = resolveTextbookPrefix(destination: destination)
        let chaptersDir = vaultRoot
            .appendingPathComponent(prefix, isDirectory: true)
            .appendingPathComponent("Chapters", isDirectory: true)
        let structure = scanExistingStructure(chaptersDir: chaptersDir)
        guard !structure.isEmpty else { return "" }

        return structure.keys.sorted().map { cat in
            let subs = (structure[cat] ?? []).sorted().joined(separator: ", ")
            return "- \(cat): [\(subs)]"
        }.joined(separator: "\n")
    }

    @discardableResult
    func write(
        note: ReelSynthesis,
        destinationOverride: String = "Auto-Detect",
        visualNotesOverride: String = "",
        accountOverride: String = "",
        rebuildIndexesAfter: Bool = true
    ) throws -> String {
        let resolvedVisuals = visualNotesOverride.isEmpty ? note.media.visualDescription : visualNotesOverride
        let resolvedAuthor = accountOverride.trimmingCharacters(in: CharacterSet(charactersIn: " @")).isEmpty
            ? note.creator
            : accountOverride.trimmingCharacters(in: CharacterSet(charactersIn: " @"))

        let updatedMedia = ExtractedReelMedia(
            shortcode: note.media.shortcode,
            author: resolvedAuthor,
            caption: note.media.caption,
            permalink: note.media.permalink,
            transcript: note.media.transcript,
            visualDescription: resolvedVisuals,
            keyframes: note.media.keyframes,
            tempVideoURL: note.media.tempVideoURL
        )

        return try writeEntry(
            media: updatedMedia,
            synthesis: note,
            destination: destinationOverride,
            rebuildIndexesAfter: rebuildIndexesAfter
        )
    }

    @discardableResult
    func writeEntry(
        media: ExtractedReelMedia,
        synthesis: ReelSynthesis? = nil,
        destination: String = "Auto-Detect",
        rebuildIndexesAfter: Bool = true
    ) throws -> String {
        guard let vaultRoot = resolveVaultURL() else {
            throw VaultWriterError.vaultNotConfigured
        }
        let didStart = vaultRoot.startAccessingSecurityScopedResource()
        defer { if didStart { vaultRoot.stopAccessingSecurityScopedResource() } }

        let vaultPrefix = resolveTextbookPrefix(destination: destination)
        let textbookDir = vaultRoot.appendingPathComponent(vaultPrefix, isDirectory: true)
        let chaptersDir = textbookDir.appendingPathComponent("Chapters", isDirectory: true)
        let entriesDir = textbookDir.appendingPathComponent("Entries", isDirectory: true)

        try ensureDirectory(textbookDir)
        try ensureDirectory(chaptersDir)
        try ensureDirectory(entriesDir)

        let existingStructure = scanExistingStructure(chaptersDir: chaptersDir)
        let parsed = parseAndStripVLMHeaders(from: media.visualDescription)
        let title = (synthesis?.title.isEmpty == false)
            ? synthesis!.title
            : deriveTitle(caption: media.caption, transcript: media.transcript, visuals: parsed.cleanVisuals, shortcode: media.shortcode)

        let assignments = classifyOrCreateCategoryAndSubcategory(
            title: title,
            caption: media.caption,
            transcript: media.transcript,
            visuals: media.visualDescription,
            existingStructure: existingStructure
        )

        let dateStamp = ISO8601DateFormatter.string(
            from: Date(),
            timeZone: .current,
            formatOptions: [.withFullDate]
        )
        let safeTitleSlug = slugifyFilename(title)
        let entryFilename = "\(dateStamp) - \(safeTitleSlug) [\(media.shortcode)].md"
        let entryURL = entriesDir.appendingPathComponent(entryFilename)

        let markdown = renderEntryMarkdown(
            media: media,
            synthesis: synthesis,
            cleanVisuals: parsed.cleanVisuals,
            title: title,
            dateStamp: dateStamp,
            vaultPrefix: vaultPrefix,
            assignments: assignments
        )
        try coordinatedWrite(markdown, to: entryURL)

        if rebuildIndexesAfter {
            try rebuildTextbookIndexes(textbookDir: textbookDir, vaultPrefix: vaultPrefix)
        }

        return "\(vaultPrefix)/Entries/\(entryFilename)"
    }

    func rebuildIndexes(destination: String = "Auto-Detect") throws {
        guard let vaultRoot = resolveVaultURL() else {
            throw VaultWriterError.vaultNotConfigured
        }
        let didStart = vaultRoot.startAccessingSecurityScopedResource()
        defer { if didStart { vaultRoot.stopAccessingSecurityScopedResource() } }

        let vaultPrefix = resolveTextbookPrefix(destination: destination)
        let textbookDir = vaultRoot.appendingPathComponent(vaultPrefix, isDirectory: true)
        try rebuildTextbookIndexes(textbookDir: textbookDir, vaultPrefix: vaultPrefix)
    }

    /// Creates directories step-by-step using NSFileCoordinator so iCloud Drive / Files provider grants write access cleanly
    private func ensureDirectory(_ dirURL: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue {
            return
        }

        var coordError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: dirURL, options: .forMerging, error: &coordError) { targetURL in
            do {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true, attributes: nil)
            } catch {
                writeError = error
            }
        }
        if let writeError { throw writeError }
        if let coordError { throw coordError }
    }

    private func coordinatedWrite(_ text: String, to fileURL: URL) throws {
        var coordError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: fileURL, options: .forReplacing, error: &coordError) { targetURL in
            do {
                try text.write(to: targetURL, atomically: true, encoding: .utf8)
            } catch {
                writeError = error
            }
        }
        if let writeError { throw writeError }
        if let coordError { throw coordError }
    }

    /// Formats custom textbook names (e.g. "test" -> "Test-Textbook") so they match MyInstagramSaves-Textbook
    private func resolveTextbookPrefix(destination: String) -> String {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty
            || trimmed.caseInsensitiveCompare("Auto-Detect") == .orderedSame
            || trimmed.caseInsensitiveCompare("My Saves") == .orderedSame
            || trimmed.caseInsensitiveCompare("Mine") == .orderedSame {
            return Self.defaultTextbookName
        }
        if trimmed.hasPrefix("@") {
            let cleanUser = slugify(String(trimmed.dropFirst()))
            return "Reel-Textbook-\(cleanUser)"
        }
        let cleaned = slugify(trimmed)
        if cleaned.lowercased().hasSuffix("-textbook") || cleaned.lowercased().hasPrefix("reel-textbook") {
            return cleaned
        }
        let capitalized = cleaned.prefix(1).uppercased() + cleaned.dropFirst()
        return "\(capitalized)-Textbook"
    }

    private func parseAndStripVLMHeaders(from rawVisuals: String) -> (category: String?, subcategory: String?, cleanVisuals: String) {
        var parsedCat: String?
        var parsedSub: String?
        var bodyLines: [String] = []

        for line in rawVisuals.components(separatedBy: CharacterSet.newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.uppercased().hasPrefix("CATEGORY:") {
                parsedCat = String(trimmed.dropFirst(9)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if trimmed.uppercased().hasPrefix("SUBCATEGORY:") {
                parsedSub = String(trimmed.dropFirst(12)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if trimmed.uppercased().hasPrefix("VISUALS:") {
                let rest = String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { bodyLines.append(rest) }
            } else {
                bodyLines.append(line)
            }
        }
        return (parsedCat, parsedSub, bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func hasWholeWord(_ term: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: term.lowercased())
        return text.range(of: "\\b\(escaped)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func isSemanticallyCoherent(contentText: String, candidateLabel: String) -> Bool {
        guard let embedder = NLEmbedding.sentenceEmbedding(for: .english) else { return true }
        let sample = String(contentText.prefix(500))
        let distance = embedder.distance(between: sample, and: candidateLabel)
        return distance < 1.10
    }

    private func classifyOrCreateCategoryAndSubcategory(
        title: String,
        caption: String,
        transcript: String,
        visuals: String,
        existingStructure: [String: [String]]
    ) -> [(String, String)] {
        let parsed = parseAndStripVLMHeaders(from: visuals)
        let fullContent = "\(title) \(caption) \(transcript) \(parsed.cleanVisuals)"

        if let rawCat = parsed.category, !rawCat.isEmpty,
           let rawSub = parsed.subcategory, !rawSub.isEmpty {
            let cleanCatLabel = stripNumberPrefix(slugify(rawCat))
            let cleanSubLabel = slugify(rawSub)

            if isSemanticallyCoherent(contentText: fullContent, candidateLabel: "\(cleanCatLabel) \(cleanSubLabel)") {
                if let matchedCat = existingStructure.keys.first(where: {
                    stripNumberPrefix($0).caseInsensitiveCompare(cleanCatLabel) == .orderedSame
                    || stripNumberPrefix($0).localizedCaseInsensitiveContains(cleanCatLabel)
                    || cleanCatLabel.localizedCaseInsensitiveContains(stripNumberPrefix($0))
                }) {
                    let matchedSub = (existingStructure[matchedCat] ?? []).first(where: {
                        $0.caseInsensitiveCompare(cleanSubLabel) == .orderedSame
                        || $0.localizedCaseInsensitiveContains(cleanSubLabel)
                        || cleanSubLabel.localizedCaseInsensitiveContains($0)
                    }) ?? cleanSubLabel
                    return [(matchedCat, matchedSub)]
                }

                if let seedMatch = Self.seedChapters.first(where: {
                    stripNumberPrefix($0.chapter).localizedCaseInsensitiveContains(cleanCatLabel)
                    || cleanCatLabel.localizedCaseInsensitiveContains(stripNumberPrefix($0.chapter))
                }) {
                    return [(seedMatch.chapter, cleanSubLabel)]
                }

                let nextNum = nextCategoryNumber(existingCategories: Array(existingStructure.keys))
                let numberedCat = String(format: "%02d - %@", nextNum, cleanCatLabel)
                return [(numberedCat, cleanSubLabel)]
            }
        }

        var bestMatch: (chapter: String, subcategory: String, score: Int)?
        for seed in Self.seedChapters {
            for sub in seed.subcategories {
                let hits = sub.signals.filter { hasWholeWord($0, in: fullContent) }.count
                if hits >= 2 && hits > (bestMatch?.score ?? 0) {
                    bestMatch = (seed.chapter, sub.name, hits)
                }
            }
        }
        if let bestMatch {
            return [(bestMatch.chapter, bestMatch.subcategory)]
        }

        if let embedder = NLEmbedding.sentenceEmbedding(for: .english), !existingStructure.isEmpty {
            let sample = String(fullContent.prefix(400))
            var bestSemantic: (cat: String, sub: String, dist: Double)?
            for (cat, subs) in existingStructure {
                for sub in subs {
                    let label = "\(stripNumberPrefix(cat)) \(sub)"
                    let dist = embedder.distance(between: sample, and: label)
                    if dist < 0.95 && dist < (bestSemantic?.dist ?? 10.0) {
                        bestSemantic = (cat, sub, dist)
                    }
                }
            }
            if let bestSemantic {
                return [(bestSemantic.cat, bestSemantic.sub)]
            }
        }

        let synthesized = synthesizeTopicLabel(from: fullContent)
        let nextNum = nextCategoryNumber(existingCategories: Array(existingStructure.keys))
        let numberedCat = String(format: "%02d - %@", nextNum, synthesized.category)
        return [(numberedCat, synthesized.subcategory)]
    }

    private func synthesizeTopicLabel(from text: String) -> (category: String, subcategory: String) {
        let sample = String(text.prefix(600))
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = sample
        var counts: [String: Int] = [:]
        tagger.enumerateTags(
            in: sample.startIndex..<sample.endIndex,
            unit: .word,
            scheme: .lexicalClass,
            options: [.omitPunctuation, .omitWhitespace]
        ) { tag, range in
            if tag == .noun {
                let word = String(sample[range]).capitalized
                if word.count >= 4 {
                    counts[word, default: 0] += 1
                }
            }
            return true
        }
        let topNouns = counts.sorted { $0.value > $1.value }.prefix(2).map(\.key)
        if topNouns.count >= 2 {
            return (topNouns[0], "\(topNouns[0]) & \(topNouns[1])")
        } else if let first = topNouns.first {
            return (first, "General \(first)")
        }
        return ("General Reference", "Uncategorized Notes")
    }

    private func renderEntryMarkdown(
        media: ExtractedReelMedia,
        synthesis: ReelSynthesis?,
        cleanVisuals: String,
        title: String,
        dateStamp: String,
        vaultPrefix: String,
        assignments: [(String, String)]
    ) -> String {
        let subLinks = assignments.map { (cat, subcat) in
            let catSlug = slugify(cat)
            let subSlug = slugify(subcat)
            return "[[\(vaultPrefix)/Chapters/\(catSlug)/\(subSlug)|\(subcat)]]"
        }.joined(separator: ", ")

        let bullets = (synthesis?.keyTakeaways.isEmpty == false)
            ? synthesis!.keyTakeaways
            : extractTakeawayBullets(caption: media.caption, transcript: media.transcript, visuals: cleanVisuals)
        let escapedTitle = title.replacingOccurrences(of: "\"", with: "'")
        let cleanAuthor = media.author.trimmingCharacters(in: CharacterSet(charactersIn: " @"))

        return """
        ---
        title: "\(escapedTitle)"
        shortcode: "\(media.shortcode)"
        author: "@\(cleanAuthor)"
        source_url: "\(media.permalink)"
        date_saved: "\(dateStamp)"
        chapters:
        \(assignments.map { "  - \"\($0.0) / \($0.1)\"" }.joined(separator: "\n"))
        ---

        # \(title)

        **Source:** [@\(cleanAuthor)](\(media.permalink)) | **Saved:** \(dateStamp)  
        **Filed Under:** \(subLinks)

        ## Key Takeaways
        \(bullets.map { "- \($0)" }.joined(separator: "\n"))

        ## Visual Breakdown (SmolVLM2-2.2B)
        \(cleanVisuals.isEmpty ? "_No visual description generated._" : cleanVisuals)

        ## Spoken Transcript
        \(media.transcript.isEmpty ? "_No spoken dialogue detected._" : media.transcript)

        ## Original Caption
        \(media.caption.isEmpty ? "_No caption._" : media.caption)
        """
    }

    private struct IndexedEntry {
        let filenameBase: String
        let title: String
        let author: String
        let dateSaved: String
        let assignments: [(String, String)]
    }

    private func rebuildTextbookIndexes(textbookDir: URL, vaultPrefix: String) throws {
        let fm = FileManager.default
        let entriesDir = textbookDir.appendingPathComponent("Entries", isDirectory: true)
        let chaptersDir = textbookDir.appendingPathComponent("Chapters", isDirectory: true)
        try ensureDirectory(chaptersDir)

        let entryFiles = (try? fm.contentsOfDirectory(at: entriesDir, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent } ?? []

        var parsedEntries: [IndexedEntry] = []
        var tree: [String: [String: [IndexedEntry]]] = [:]

        for file in entryFiles {
            guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let entry = parseStoredEntry(filename: file.deletingPathExtension().lastPathComponent, content: content)
            parsedEntries.append(entry)
            for (cat, sub) in entry.assignments {
                tree[cat, default: [:]][sub, default: []].append(entry)
            }
        }

        let sortedCategories = tree.keys.sorted()
        var masterLines: [String] = [
            "# \(vaultPrefix) — Master Index",
            "",
            "**Total Entries:** \(parsedEntries.count) | **Chapters:** \(sortedCategories.count)",
            "",
            "## Chapters"
        ]

        for cat in sortedCategories {
            let catSlug = slugify(cat)
            let catFolder = chaptersDir.appendingPathComponent(catSlug, isDirectory: true)
            try ensureDirectory(catFolder)

            let subs = tree[cat] ?? [:]
            let sortedSubs = subs.keys.sorted()
            let totalInCat = sortedSubs.reduce(0) { $0 + (subs[$1]?.count ?? 0) }

            masterLines.append("- [[\(vaultPrefix)/Chapters/\(catSlug)/\(catSlug)|\(cat)]] (\(totalInCat) entries)")

            var chapterLines: [String] = [
                "# \(cat)",
                "",
                "← Back to [[\(vaultPrefix)/00_Master_Index|Master Index]]",
                "",
                "## Subchapters"
            ]

            for sub in sortedSubs {
                let subSlug = slugify(sub)
                let entriesInSub = subs[sub] ?? []
                chapterLines.append("- [[\(vaultPrefix)/Chapters/\(catSlug)/\(subSlug)|\(sub)]] (\(entriesInSub.count) entries)")

                var subLines: [String] = [
                    "# \(sub)",
                    "",
                    "← Back to [[\(vaultPrefix)/Chapters/\(catSlug)/\(catSlug)|\(cat)]] | [[\(vaultPrefix)/00_Master_Index|Master Index]]",
                    "",
                    "## Entries (\(entriesInSub.count))"
                ]

                for item in entriesInSub {
                    subLines.append("- [[\(vaultPrefix)/Entries/\(item.filenameBase)|\(item.title)]] — `@\(item.author)` (\(item.dateSaved))")
                }

                let subFile = catFolder.appendingPathComponent("\(subSlug).md")
                try coordinatedWrite(subLines.joined(separator: "\n"), to: subFile)
            }

            let catIndexFile = catFolder.appendingPathComponent("\(catSlug).md")
            try coordinatedWrite(chapterLines.joined(separator: "\n"), to: catIndexFile)
        }

        let masterIndexFile = textbookDir.appendingPathComponent("00_Master_Index.md")
        try coordinatedWrite(masterLines.joined(separator: "\n"), to: masterIndexFile)
    }

    private func parseStoredEntry(filename: String, content: String) -> IndexedEntry {
        var title = filename
        var author = "unknown"
        var dateSaved = ""
        var assignments: [(String, String)] = []

        for line in content.components(separatedBy: CharacterSet.newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("title:") {
                title = trimmed.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            } else if trimmed.hasPrefix("author:") {
                author = trimmed.dropFirst(7).trimmingCharacters(in: CharacterSet(charactersIn: " \"'@"))
            } else if trimmed.hasPrefix("date_saved:") {
                dateSaved = trimmed.dropFirst(11).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            } else if trimmed.hasPrefix("- \"") && trimmed.contains(" / ") {
                let cleaned = trimmed.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                let parts = cleaned.components(separatedBy: " / ")
                if parts.count >= 2 {
                    assignments.append((parts[0], parts[1]))
                }
            }
        }

        if assignments.isEmpty {
            assignments.append(("99 - Uncategorized", "General Notes"))
        }

        return IndexedEntry(
            filenameBase: filename,
            title: title,
            author: author,
            dateSaved: dateSaved,
            assignments: assignments
        )
    }

    private func scanExistingStructure(chaptersDir: URL) -> [String: [String]] {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: chaptersDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return [:]
        }
        var result: [String: [String]] = [:]
        for folder in folders {
            let isDir = (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let catName = folder.lastPathComponent
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let subs = files
                .filter { $0.pathExtension.lowercased() == "md" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .filter { $0 != catName }
            result[catName] = subs
        }
        return result
    }

    private func deriveTitle(caption: String, transcript: String, visuals: String, shortcode: String) -> String {
        let candidate = [caption, transcript, visuals]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "Instagram Reel \(shortcode)"

        let firstSentence = candidate
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.count >= 8 } ?? candidate

        let words = firstSentence.split(separator: " ").prefix(10)
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? "Instagram Reel \(shortcode)" : joined
    }

    private func extractTakeawayBullets(caption: String, transcript: String, visuals: String) -> [String] {
        let combined = [caption, transcript, visuals].joined(separator: ". ")
        let sentences = combined
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 25 && $0.count <= 220 }

        let unique = Array(NSOrderedSet(array: sentences)).compactMap { $0 as? String }
        if unique.isEmpty {
            return ["Captured from Instagram Reel for visual and audio reference."]
        }
        return Array(unique.prefix(4))
    }

    private func stripNumberPrefix(_ label: String) -> String {
        label.replacingOccurrences(of: #"^\d+\s*-\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func nextCategoryNumber(existingCategories: [String]) -> Int {
        let nums = existingCategories.compactMap { cat -> Int? in
            let prefix = cat.components(separatedBy: " - ").first ?? ""
            return Int(prefix.trimmingCharacters(in: .whitespaces))
        }
        return max(10, (nums.max() ?? 9) + 1)
    }

    private func slugify(_ input: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = input.components(separatedBy: invalid).joined(separator: " ")
        return cleaned
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func slugifyFilename(_ input: String) -> String {
        let base = slugify(input)
        return String(base.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
