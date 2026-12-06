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

        let fm = FileManager.default
        let vaultPrefix = resolveTextbookPrefix(destination: destination)
        let textbookDir = vaultRoot.appendingPathComponent(vaultPrefix, isDirectory: true)
        let chaptersDir = textbookDir.appendingPathComponent("Chapters", isDirectory: true)
        let entriesDir = textbookDir.appendingPathComponent("Entries", isDirectory: true)

        try fm.createDirectory(at: chaptersDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: entriesDir, withIntermediateDirectories: true)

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
        try markdown.write(to: entryURL, atomically: true, encoding: .utf8)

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
        return slugify(trimmed)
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
