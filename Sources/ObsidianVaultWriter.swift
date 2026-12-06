import Foundation
import NaturalLanguage

final class ObsidianVaultWriter {
    static let defaultTextbookName = "Reel-Textbook"
    private let bookmarkKey = "obsidian_vault_bookmark"

    private static let seedChapters: [(chapter: String, signals: [String])] = [
        ("01 - AI Models & Foundation Labs", ["llm", "gpt", "claude", "gemini", "deepseek", "qwen", "llama", "mistral", "grok", "reasoning", "fine-tune", "lora", "gguf", "quantization", "benchmark", "vlm", "multimodal", "openai", "anthropic"]),
        ("02 - AI Harnesses, Agents & Coding", ["claude code", "codex", "aider", "cline", "cursor", "windsurf", "agent", "multi-agent", "langgraph", "crewai", "mcp", "model context protocol", "rag", "vector", "embedding", "memory", "vibe coding", "ide", "copilot"]),
        ("03 - AI Workflows & Automation", ["n8n", "make.com", "zapier", "automation", "workflow", "webhook", "prompt", "system prompt", "playwright", "puppeteer", "browser-use", "scrape", "scraper", "lead gen", "outreach", "crm"]),
        ("04 - Generative Media & Content", ["sora", "runway", "kling", "veo", "wan", "luma", "minimax", "video generation", "comfyui", "flux", "midjourney", "stable diffusion", "elevenlabs", "whisper", "tts", "voice", "suno", "hook", "viral", "carousel", "capcut", "editing"]),
        ("05 - Full-Stack, Data & SaaS", ["react", "next.js", "tailwind", "swift", "swiftui", "xcode", "ios", "python", "typescript", "postgres", "supabase", "firebase", "sqlite", "redis", "fastapi", "node", "docker", "api", "database", "saas", "stripe", "mvp"]),
        ("06 - Hardware & Local Inference", ["rtx", "gpu", "vram", "unified memory", "mac studio", "ryzen", "dgx", "mini pc", "3090", "4090", "5090", "ollama", "llama.cpp", "vllm", "lm studio", "mlx", "local", "tpu", "raspberry pi", "esp32", "robot"]),
        ("07 - Security, Privacy & OSINT", ["osint", "recon", "shodan", "geolocation", "metadata", "dork", "pentest", "vulnerability", "cve", "exploit", "prompt injection", "privacy", "opsec", "self-host", "wireguard", "tailscale", "vpn", "homelab"]),
        ("08 - Business, Finance & Growth", ["startup", "founder", "venture capital", "mrr", "arr", "marketing", "seo", "ads", "shopify", "ecommerce", "real estate", "investing", "sales", "pricing", "monetization", "brand"]),
        ("09 - Health, Lifestyle & Productivity", ["workout", "fitness", "nutrition", "protein", "sleep", "dopamine", "focus", "habit", "productivity", "mindset", "book", "study", "travel", "cooking", "recipe"]),
        ("10 - Tech News & Commentary", ["regulation", "congress", "lawsuit", "copyright", "antitrust", "nvidia", "meta", "google", "microsoft", "acquisition", "career", "interview", "news"])
    ]

    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "you", "your", "are", "was", "were", "have", "has",
        "had", "not", "but", "what", "all", "can", "her", "his", "one", "our", "out", "use", "using",
        "used", "how", "why", "when", "where", "who", "which", "their", "them", "they", "from", "into",
        "just", "like", "make", "makes", "made", "more", "most", "new", "now", "only", "other", "over",
        "such", "than", "then", "there", "these", "those", "through", "very", "way", "well", "will",
        "would", "could", "should", "about", "after", "also", "back", "because", "been", "before",
        "being", "between", "both", "come", "day", "did", "does", "doing", "done", "down", "each",
        "even", "every", "first", "get", "gets", "getting", "give", "goes", "going", "good", "great",
        "here", "high", "him", "its", "keep", "know", "last", "let", "little", "long", "look", "many",
        "may", "might", "much", "must", "need", "never", "next", "off", "old", "once", "open", "own",
        "part", "people", "place", "point", "put", "right", "same", "say", "says", "see", "seem",
        "set", "she", "show", "shows", "since", "some", "something", "still", "take", "takes", "tell",
        "thing", "things", "think", "time", "today", "too", "try", "trying", "two", "under", "until",
        "want", "wants", "work", "works", "working", "world", "year", "years", "reel", "reels", "video",
        "instagram", "post", "link", "bio", "comment", "follow", "save", "share", "watch", "really", "actually"
    ]

    private struct IndexedEntry {
        let shortcode: String
        let url: String
        let account: String
        let headline: String
        let trigger: String
        let transcript: String
        let visuals: String
        let placements: [(cat: String, subcat: String)]
    }

    // MARK: - Vault Bookmark Persistence

    func saveVaultBookmark(url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let bookmarkData = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey)
    }

    func resolveVaultURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return nil }
        if isStale { try? saveVaultBookmark(url: url) }
        return url
    }

    // MARK: - Note Writing API

    @discardableResult
    func write(
        note: AnalyzedReelNote,
        destinationOverride: String? = nil,
        visualNotesOverride: String? = nil,
        accountOverride: String? = nil
    ) throws -> String {
        guard let vaultURL = resolveVaultURL() else {
            throw NSError(
                domain: "ObsidianVaultWriter",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Obsidian vault folder is not linked."]
            )
        }

        let fields = extractFields(from: note)
        let resolvedDest = (destinationOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? destinationOverride!
            : note.destination.rawValue
        let resolvedVisuals = (visualNotesOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? visualNotesOverride!
            : fields.visuals
        let resolvedAccount = (accountOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? accountOverride!
            : fields.account

        return try saveReel(
            vaultURL: vaultURL,
            shortcode: fields.shortcode,
            reelURL: fields.url,
            caption: fields.caption,
            transcript: fields.transcript,
            visualNotes: resolvedVisuals,
            destination: resolvedDest,
            account: resolvedAccount
        )
    }

    private func extractFields(from note: AnalyzedReelNote) -> (
        shortcode: String,
        url: String,
        caption: String,
        transcript: String,
        visuals: String,
        account: String
    ) {
        var map: [String: String] = [:]
        for child in Mirror(reflecting: note).children {
            guard let label = child.label?.lowercased() else { continue }
            if let str = child.value as? String {
                map[label] = str
            } else if let urlVal = child.value as? URL {
                map[label] = urlVal.absoluteString
            }
        }

        func firstValue(_ keys: [String], fallback: String = "") -> String {
            for k in keys {
                if let val = map[k], !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return val
                }
            }
            return fallback
        }

        let url = firstValue(["url", "reelurl", "sourceurl", "posturl", "link"])
        let shortcode = firstValue(["shortcode", "code", "id"], fallback: extractShortcode(from: url))
        let caption = firstValue(["caption", "description", "postcaption", "title"])
        let transcript = firstValue(["transcript", "spokentranscript", "audiotranscript", "speech"])
        let visuals = firstValue(["visualnotes", "ocrtext", "visuals", "onscreentext", "summary", "notes"])
        let account = firstValue(["account", "username", "author", "handle"], fallback: "ios-shortcut")

        return (shortcode, url, caption, transcript, visuals, account)
    }

    @discardableResult
    func saveReel(
        vaultURL: URL,
        shortcode: String,
        reelURL: String,
        caption: String,
        transcript: String,
        visualNotes: String,
        destination: String = "Auto-Detect",
        account: String = "ios-shortcut"
    ) throws -> String {
        let accessGranted = vaultURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { vaultURL.stopAccessingSecurityScopedResource() } }

        let textbookPrefix = resolveTextbookPrefix(destination: destination)
        let textbookDir = vaultURL.appendingPathComponent(textbookPrefix, isDirectory: true)
        let entriesDir = textbookDir.appendingPathComponent("Entries", isDirectory: true)
        let chaptersDir = textbookDir.appendingPathComponent("Chapters", isDirectory: true)

        let fm = FileManager.default
        try fm.createDirectory(at: entriesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: chaptersDir, withIntermediateDirectories: true)

        let cleanCode = extractShortcode(from: shortcode.isEmpty ? reelURL : shortcode)
        let rawHead = !transcript.isEmpty ? transcript : (!visualNotes.isEmpty ? visualNotes : (!caption.isEmpty ? caption : cleanCode))
        let firstSentence = rawHead.components(separatedBy: ".").first?
            .components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? cleanCode
        let headline = String((firstSentence.isEmpty ? cleanCode : firstSentence).prefix(95))
        let trigger = extractDMTrigger(caption: caption, transcript: transcript)

        let existingStructure = loadExistingStructure(chaptersDir: chaptersDir)
        let placements = classifyOrCreateCategoryAndSubcategory(
            headline: headline,
            caption: caption,
            transcript: transcript,
            visuals: visualNotes,
            existingStructure: existingStructure
        )

        let entry = IndexedEntry(
            shortcode: cleanCode,
            url: reelURL,
            account: account,
            headline: headline,
            trigger: trigger,
            transcript: transcript.trimmingCharacters(in: .whitespacesAndNewlines),
            visuals: visualNotes.trimmingCharacters(in: .whitespacesAndNewlines),
            placements: placements
        )

        let entryFile = entriesDir.appendingPathComponent("\(cleanCode).md")
        try renderEntryMarkdown(entry, vaultPrefix: textbookPrefix).write(to: entryFile, atomically: true, encoding: .utf8)
        try rebuildTextbookIndexes(textbookDir: textbookDir, vaultPrefix: textbookPrefix)

        let primary = entry.placements.first
        return "\(textbookPrefix)/Chapters/\(primary?.cat ?? "General")/\(primary?.subcat ?? "General Insights")"
    }

    // MARK: - Textbook Folder Routing

    private func resolveTextbookPrefix(destination: String) -> String {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty
            || trimmed.caseInsensitiveCompare("Auto-Detect") == .orderedSame
            || trimmed.caseInsensitiveCompare("My Saves") == .orderedSame {
            return Self.defaultTextbookName
        }
        // Typing "test" creates PrimeAgentMemory/test/ directly; "@username" creates Reel-Textbook-username
        if trimmed.hasPrefix("@") {
            let cleanUser = slugify(String(trimmed.dropFirst()))
            return "\(Self.defaultTextbookName)-\(cleanUser)"
        }
        return slugify(trimmed)
    }

    // MARK: - Dynamic Category + Subcategory Recognition

    private func loadExistingStructure(chaptersDir: URL) -> [String: [String]] {
        let fm = FileManager.default
        var structure: [String: [String]] = [:]
        guard let catFolders = try? fm.contentsOfDirectory(at: chaptersDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return structure
        }
        for folder in catFolders {
            let isDir = (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let catName = folder.lastPathComponent
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let subcats = files
                .filter { $0.pathExtension.lowercased() == "md" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .filter { $0 != catName }
            structure[catName] = subcats
        }
        return structure
    }

    private func classifyOrCreateCategoryAndSubcategory(
        headline: String,
        caption: String,
        transcript: String,
        visuals: String,
        existingStructure: [String: [String]]
    ) -> [(cat: String, subcat: String)] {
        let combinedText = [headline, caption, transcript, String(visuals.prefix(900))].joined(separator: "\n")
        let lowerBlob = combinedText.lowercased()
        let extractedTopics = extractTopicsWithNLP(from: combinedText)

        // Step 1: Check if an existing Subcategory in this textbook already fits
        var bestSubMatch: (score: Int, cat: String, subcat: String)?
        for (cat, subcats) in existingStructure {
            for subcat in subcats {
                let score = scoreLabelMatch(label: subcat, blob: lowerBlob, extractedTopics: extractedTopics)
                if score >= 3, (bestSubMatch == nil || score > bestSubMatch!.score) {
                    bestSubMatch = (score, cat, subcat)
                }
            }
        }
        if let subMatch = bestSubMatch {
            return [(subMatch.cat, subMatch.subcat)]
        }

        // Step 2: Match against existing Category folders OR starter seed Categories
        var bestCatMatch: (score: Int, cat: String)?

        for existingCat in existingStructure.keys {
            let cleanLabel = stripNumberPrefix(existingCat)
            let score = scoreLabelMatch(label: cleanLabel, blob: lowerBlob, extractedTopics: extractedTopics)
            if score >= 2, (bestCatMatch == nil || score > bestCatMatch!.score) {
                bestCatMatch = (score, existingCat)
            }
        }

        for seed in Self.seedChapters {
            var hits = 0
            for sig in seed.signals {
                if lowerBlob.contains(sig) {
                    hits += (sig.contains(" ") ? 2 : 1)
                }
            }
            if hits >= 2 {
                let coreTitle = stripNumberPrefix(seed.chapter).lowercased()
                let resolvedName = existingStructure.keys.first(where: { $0.lowercased().contains(coreTitle) }) ?? seed.chapter
                if bestCatMatch == nil || hits > bestCatMatch!.score {
                    bestCatMatch = (hits, resolvedName)
                }
            }
        }

        // Step 3: Resolve or mint the Category, then mint a specific Subcategory inside it
        if let catMatch = bestCatMatch {
            let newSub = synthesizeSubcategoryName(
                topics: extractedTopics,
                headline: headline,
                excludingCategoryTitle: stripNumberPrefix(catMatch.cat)
            )
            return [(catMatch.cat, newSub)]
        } else {
            let (newCategoryTitle, newSubcategoryTitle) = synthesizeNewCategoryAndSubcategory(
                topics: extractedTopics,
                headline: headline,
                existingCategories: Array(existingStructure.keys)
            )
            return [(newCategoryTitle, newSubcategoryTitle)]
        }
    }

    private func synthesizeNewCategoryAndSubcategory(
        topics: [String],
        headline: String,
        existingCategories: [String]
    ) -> (cat: String, subcat: String) {
        let nextNum = nextCategoryNumber(existingCategories: existingCategories)
        let prefix = String(format: "%02d - ", nextNum)

        let primaryTopic = topics.first(where: { $0.count >= 3 }) ?? fallbackTopicFromHeadline(headline)
        let broadDomain = inferBroadDomainName(for: primaryTopic) ?? slugify(primaryTopic)

        let secondaryTopic = topics.first(where: {
            $0.lowercased() != broadDomain.lowercased() && !$0.lowercased().contains(broadDomain.lowercased())
        })

        let subcat: String
        if let sec = secondaryTopic {
            subcat = slugify(sec)
        } else if primaryTopic.lowercased() != broadDomain.lowercased() {
            subcat = slugify(primaryTopic)
        } else {
            subcat = slugify("\(broadDomain) Guides & Breakdowns")
        }

        return ("\(prefix)\(broadDomain)", subcat)
    }

    private func inferBroadDomainName(for topic: String) -> String? {
        guard let embedding = NLEmbedding.wordEmbedding(for: .english) else { return nil }
        let anchors = [
            "Cooking & Culinary", "Automotive & Cars", "Music Production", "Fitness & Training",
            "Personal Finance", "Architecture & Design", "Photography & Film", "Gaming & Esports",
            "Fashion & Style", "Woodworking & DIY", "Psychology & Mindset", "Science & Engineering",
            "Travel & Outdoors", "Sports & Athletics", "Crypto & Web3", "E-Commerce & Retail"
        ]
        var bestAnchor: (dist: Double, name: String)?
        let queryWord = topic.components(separatedBy: " ").last?.lowercased() ?? topic.lowercased()
        guard embedding.contains(queryWord) else { return nil }

        for anchor in anchors {
            let anchorKey = anchor.components(separatedBy: " ").first?.lowercased() ?? ""
            if embedding.contains(anchorKey) {
                let d = embedding.distance(between: queryWord, and: anchorKey)
                if d < 0.85, (bestAnchor == nil || d < bestAnchor!.dist) {
                    bestAnchor = (d, anchor)
                }
            }
        }
        return bestAnchor?.name
    }

    private func nextCategoryNumber(existingCategories: [String]) -> Int {
        let seedMax = Self.seedChapters.count
        let diskMax = existingCategories.compactMap { name -> Int? in
            let numPart = name.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespaces) ?? ""
            return Int(numPart)
        }.max() ?? 0
        return max(seedMax, diskMax) + 1
    }

    private func extractTopicsWithNLP(from text: String) -> [String] {
        var scores: [String: Int] = [:]

        let entityTagger = NLTagger(tagSchemes: [.nameType])
        entityTagger.string = text
        let entityOptions: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        entityTagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: entityOptions) { tag, range in
            if let tag = tag, [.organizationName, .personalName, .placeName].contains(tag) {
                let raw = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleaned = cleanTopicPhrase(raw)
                if cleaned.count >= 2 && !Self.stopWords.contains(cleaned.lowercased()) {
                    scores[cleaned, default: 0] += 4
                }
            }
            return true
        }

        let lexTagger = NLTagger(tagSchemes: [.lexicalClass])
        lexTagger.string = text
        var tokens: [(word: String, tag: NLTag?)] = []
        lexTagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            let w = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if w.count >= 3 { tokens.append((w, tag)) }
            return true
        }

        for i in 0..<tokens.count {
            let cur = tokens[i]
            let low = cur.word.lowercased()
            guard !Self.stopWords.contains(low) else { continue }

            let hasUpperMid = cur.word.dropFirst().contains(where: { $0.isUppercase })
            let isAcronym = cur.word.count >= 2 && cur.word.count <= 6 && cur.word == cur.word.uppercased() && cur.word.allSatisfy(\.isLetter)
            if hasUpperMid || isAcronym {
                scores[cur.word, default: 0] += 3
            } else if cur.tag == .noun {
                scores[cur.word.capitalized, default: 0] += 1
            }

            if i + 1 < tokens.count {
                let next = tokens[i + 1]
                let nextLow = next.word.lowercased()
                if !Self.stopWords.contains(nextLow),
                   (cur.tag == .noun || cur.tag == .adjective),
                   next.tag == .noun {
                    let bigram = "\(cur.word.capitalized) \(next.word.capitalized)"
                    scores[bigram, default: 0] += 2
                }
            }
        }

        return scores
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.count > $1.key.count }
            .map(\.key)
    }

    private func scoreLabelMatch(label: String, blob: String, extractedTopics: [String]) -> Int {
        let labelLower = label.lowercased()
        if blob.contains(labelLower) { return 5 }

        let tokens = labelLower
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !Self.stopWords.contains($0) && $0 != "workflows" && $0 != "tools" && $0 != "systems" && $0 != "guides" && $0 != "breakdowns" }

        guard !tokens.isEmpty else { return 0 }

        var score = 0
        let topicSet = Set(extractedTopics.map { $0.lowercased() })
        for tok in tokens {
            if topicSet.contains(where: { $0.contains(tok) || tok.contains($0) }) {
                score += 2
            } else if blob.contains(tok) {
                score += 1
            }
        }
        return score
    }

    private func synthesizeSubcategoryName(topics: [String], headline: String, excludingCategoryTitle: String) -> String {
        let excluded = excludingCategoryTitle.lowercased()
        let filtered = topics.filter { !excluded.contains($0.lowercased()) }

        if let twoWord = filtered.first(where: { $0.contains(" ") && $0.count <= 28 }) {
            return slugify(twoWord)
        }

        let singles = filtered.filter { !$0.contains(" ") && $0.count >= 2 }
        if singles.count >= 2 {
            let combined = "\(singles[0]) & \(singles[1])"
            if combined.count <= 32 { return slugify(combined) }
        }
        if let first = singles.first {
            return slugify("\(first) Workflows & Insights")
        }

        return fallbackTopicFromHeadline(headline)
    }

    private func fallbackTopicFromHeadline(_ headline: String) -> String {
        let words = headline
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && !Self.stopWords.contains($0.lowercased()) }
            .prefix(2)
            .map(\.capitalized)
        return words.isEmpty ? "General Insights" : slugify(words.joined(separator: " "))
    }

    private func stripNumberPrefix(_ chapter: String) -> String {
        if let range = chapter.range(of: #"^\d+\s*-\s*"#, options: .regularExpression) {
            return String(chapter[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return chapter
    }

    private func cleanTopicPhrase(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == trimmed.lowercased() ? trimmed.capitalized : trimmed
    }

    private func extractShortcode(from input: String) -> String {
        if let regex = try? NSRegularExpression(pattern: #"/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)"#),
           let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
           let range = Range(match.range(at: 1), in: input) {
            return String(input[range])
        }
        let cleaned = slugify(input)
        return cleaned.isEmpty ? String(UUID().uuidString.prefix(11)) : cleaned
    }

    private func extractDMTrigger(caption: String, transcript: String) -> String {
        let combined = "\(caption)\n\(transcript)"
        guard let regex = try? NSRegularExpression(
            pattern: #"(?:comment|dm|type|reply)\s+["']?([A-Z0-9_-]{2,20})["']?"#,
            options: [.caseInsensitive]
        ),
        let match = regex.firstMatch(in: combined, range: NSRange(combined.startIndex..., in: combined)),
        let range = Range(match.range(at: 1), in: combined) else {
            return "None mentioned"
        }
        return String(combined[range]).uppercased()
    }

    // MARK: - Markdown Rendering & Index Rebuilder

    private func renderEntryMarkdown(_ entry: IndexedEntry, vaultPrefix: String) -> String {
        let catLinks = entry.placements.map { "\"[[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.cat))|\($0.cat)]]\"" }
        let subcatLinks = entry.placements.map { "\"[[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.subcat))|\($0.subcat)]]\"" }
        let tags = Array(Set(entry.placements.map { placement -> String in
            let cPart = stripNumberPrefix(placement.cat).lowercased().replacingOccurrences(of: " ", with: "-")
            let sPart = placement.subcat.lowercased().replacingOccurrences(of: " ", with: "-")
            return "reel-textbook/\(cPart)/\(sPart)".replacingOccurrences(of: #"[^a-z0-9_/-]"#, with: "", options: .regularExpression)
        })).sorted()

        let breadcrumbs = entry.placements.map {
            "[[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.cat))|\($0.cat)]] > [[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.subcat))|\($0.subcat)]]"
        }.joined(separator: " | ")

        return [
            "---",
            "shortcode: \(entry.shortcode)",
            "url: \(entry.url)",
            "account: \(entry.account)",
            "trigger: \"\(entry.trigger.replacingOccurrences(of: "\"", with: ""))\"",
            "categories: [\(catLinks.joined(separator: ", "))]",
            "subcategories: [\(subcatLinks.joined(separator: ", "))]",
            "tags: [\(tags.joined(separator: ", "))]",
            "---",
            "",
            "# \(entry.headline)",
            "",
            "- **Instagram:** [\(entry.shortcode)](\(entry.url)) (`\(entry.account)`)",
            "- **DM / Comment Trigger:** `\(entry.trigger)`",
            "- **Indexed In:** \(breadcrumbs)",
            "",
            "## Spoken Transcript (Speech)",
            entry.transcript.isEmpty ? "_No transcript extracted._" : entry.transcript,
            "",
            "## On-Screen Visuals & Scene Analysis (SmolVLM2-2.2B)",
            entry.visuals.isEmpty ? "_No visual description extracted._" : entry.visuals,
            ""
        ].joined(separator: "\n")
    }

    private func rebuildTextbookIndexes(textbookDir: URL, vaultPrefix: String) throws {
        let fm = FileManager.default
        let entriesDir = textbookDir.appendingPathComponent("Entries", isDirectory: true)
        let chaptersDir = textbookDir.appendingPathComponent("Chapters", isDirectory: true)

        let mdFiles = (try? fm.contentsOfDirectory(at: entriesDir, includingPropertiesForKeys: [.creationDateKey]))?
            .filter { $0.pathExtension.lowercased() == "md" } ?? []

        var allEntries: [IndexedEntry] = []
        for file in mdFiles {
            if let text = try? String(contentsOf: file, encoding: .utf8),
               let parsed = parseStoredEntry(markdown: text, fallbackCode: file.deletingPathExtension().lastPathComponent, chaptersDir: chaptersDir) {
                allEntries.append(parsed)
            }
        }

        if fm.fileExists(atPath: chaptersDir.path) {
            try fm.removeItem(at: chaptersDir)
        }
        try fm.createDirectory(at: chaptersDir, withIntermediateDirectories: true)

        var chapterIndex: [String: [String: [IndexedEntry]]] = [:]
        var triggersIndex: [String: [IndexedEntry]] = [:]
        var multiPlacedCount = 0

        for entry in allEntries {
            if entry.placements.count > 1 { multiPlacedCount += 1 }
            for (cat, subcat) in entry.placements {
                chapterIndex[cat, default: [:]][subcat, default: []].append(entry)
            }
            if !entry.trigger.isEmpty && entry.trigger.lowercased() != "none mentioned" {
                triggersIndex[entry.trigger.uppercased(), default: []].append(entry)
            }
        }

        var masterLines: [String] = [
            "# \(vaultPrefix) — Multi-Indexed Textbook",
            "",
            "> **Total Unique Entries:** `\(allEntries.count)` | **Multi-Indexed Cross-References:** `\(multiPlacedCount)` entries span multiple chapters.",
            "",
            "## Quick Navigation",
            "- [[\(vaultPrefix)/01_DM_Keyword_Triggers|DM & Comment Keyword Trigger Directory]]",
            "",
            "## Table of Contents (`Category` > `Subcategory`)",
            ""
        ]

        for cat in chapterIndex.keys.sorted() {
            let catSlug = slugify(cat)
            let catFolder = chaptersDir.appendingPathComponent(catSlug, isDirectory: true)
            try fm.createDirectory(at: catFolder, withIntermediateDirectories: true)

            let subMap = chapterIndex[cat] ?? [:]
            let uniqueCount = Set(subMap.values.flatMap { $0.map(\.shortcode) }).count
            masterLines.append("### [[\(vaultPrefix)/Chapters/\(catSlug)/\(catSlug)|\(cat)]] (\(uniqueCount) unique entries)")

            var catMocLines: [String] = [
                "# \(cat)",
                "",
                "← Back to [[\(vaultPrefix)/00_Master_Index|Master Index]]",
                "",
                "## Subchapters",
                ""
            ]

            for subcat in subMap.keys.sorted() {
                let subEntries = subMap[subcat] ?? []
                let subSlug = slugify(subcat)
                masterLines.append("- [[\(vaultPrefix)/Chapters/\(catSlug)/\(subSlug)|\(subcat)]] — **\(subEntries.count)** entries")
                catMocLines.append("- [[\(vaultPrefix)/Chapters/\(catSlug)/\(subSlug)|\(subcat)]] (\(subEntries.count) entries)")

                var subLines: [String] = [
                    "---",
                    "category: \"\(cat)\"",
                    "subcategory: \"\(subcat)\"",
                    "entry_count: \(subEntries.count)",
                    "---",
                    "",
                    "# \(cat) > \(subcat)",
                    "",
                    "← [[\(vaultPrefix)/Chapters/\(catSlug)/\(catSlug)|\(cat)]] | [[\(vaultPrefix)/00_Master_Index|Master Index]]",
                    "",
                    "Contains **\(subEntries.count)** indexed entries.",
                    "",
                    "---",
                    ""
                ]

                for e in subEntries {
                    let alsoIn = e.placements
                        .filter { !($0.cat == cat && $0.subcat == subcat) }
                        .map { "[[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.cat))|\($0.cat)]] > [[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.subcat))|\($0.subcat)]]" }

                    let safeTitle = e.headline
                        .replacingOccurrences(of: "|", with: "-")
                        .replacingOccurrences(of: "[", with: "(")
                        .replacingOccurrences(of: "]", with: ")")

                    subLines.append("## [[\(vaultPrefix)/Entries/\(e.shortcode)|\(safeTitle)]]")
                    subLines.append("- **Source:** [\(e.shortcode)](\(e.url)) (`\(e.account)`) | **Trigger:** `\(e.trigger)`")
                    if !alsoIn.isEmpty {
                        subLines.append("- **Cross-Indexed In:** \(alsoIn.joined(separator: " | "))")
                    }
                    let rawSnippet = (!e.visuals.isEmpty && !e.visuals.hasPrefix("_No ")) ? e.visuals : e.transcript
                    let cleanSnippet = rawSnippet.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanSnippet.isEmpty && !cleanSnippet.hasPrefix("_No ") {
                        let clipped = cleanSnippet.count > 320 ? String(cleanSnippet.prefix(317)) + "..." : cleanSnippet
                        subLines.append("> \(clipped)")
                    }
                    subLines.append("")
                }

                try subLines.joined(separator: "\n")
                    .write(to: catFolder.appendingPathComponent("\(subSlug).md"), atomically: true, encoding: .utf8)
            }

            masterLines.append("")
            try catMocLines.joined(separator: "\n")
                .write(to: catFolder.appendingPathComponent("\(catSlug).md"), atomically: true, encoding: .utf8)
        }

        var trigLines: [String] = [
            "# DM & Comment Keyword Trigger Directory",
            "",
            "← Back to [[\(vaultPrefix)/00_Master_Index|Master Index]]",
            "",
            "All saved posts that mentioned a specific comment/DM keyword to unlock resources, templates, or repos:",
            ""
        ]

        let sortedTriggers = triggersIndex.sorted {
            if $0.value.count != $1.value.count { return $0.value.count > $1.value.count }
            return $0.key < $1.key
        }
        for (kw, items) in sortedTriggers {
            trigLines.append("### `\(kw)` (\(items.count))")
            for e in items {
                let safeTitle = e.headline
                    .replacingOccurrences(of: "|", with: "-")
                    .replacingOccurrences(of: "[", with: "(")
                    .replacingOccurrences(of: "]", with: ")")
                trigLines.append("- [[\(vaultPrefix)/Entries/\(e.shortcode)|\(safeTitle)]] — [Open Post](\(e.url)) (`\(e.account)`)")
            }
            trigLines.append("")
        }

        try trigLines.joined(separator: "\n")
            .write(to: textbookDir.appendingPathComponent("01_DM_Keyword_Triggers.md"), atomically: true, encoding: .utf8)
        try masterLines.joined(separator: "\n")
            .write(to: textbookDir.appendingPathComponent("00_Master_Index.md"), atomically: true, encoding: .utf8)
    }

    private func parseStoredEntry(markdown: String, fallbackCode: String, chaptersDir: URL) -> IndexedEntry? {
        func firstMatch(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
                  let m = regex.firstMatch(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)),
                  let r = Range(m.range(at: 1), in: markdown) else { return nil }
            return String(markdown[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let code = firstMatch(#"^shortcode:\s*(.+)$"#) ?? fallbackCode
        let url = firstMatch(#"^url:\s*(.+)$"#) ?? "https://www.instagram.com/reel/\(code)/"
        let account = firstMatch(#"^account:\s*(.+)$"#) ?? "ios-shortcut"
        let trigger = firstMatch(#"^trigger:\s*"?([^"\n]+)"?$"#) ?? "None mentioned"
        let headline = firstMatch(#"^#\s+(.+)$"#) ?? code

        let transcript = extractSection(title: "## Spoken Transcript (Speech)", from: markdown)
        let visuals = extractSection(title: "## On-Screen Visuals & Scene Analysis (SmolVLM2-2.2B)", from: markdown)

        let savedCats = extractWikiLabels(fromLinePrefix: "categories:", in: markdown)
        let savedSubs = extractWikiLabels(fromLinePrefix: "subcategories:", in: markdown)
        var placements: [(cat: String, subcat: String)] = []
        if !savedCats.isEmpty && savedCats.count == savedSubs.count {
            placements = Array(zip(savedCats, savedSubs))
        } else {
            placements = classifyOrCreateCategoryAndSubcategory(
                headline: headline,
                caption: "",
                transcript: transcript,
                visuals: visuals,
                existingStructure: loadExistingStructure(chaptersDir: chaptersDir)
            )
        }

        return IndexedEntry(
            shortcode: code,
            url: url,
            account: account,
            headline: headline,
            trigger: trigger,
            transcript: transcript,
            visuals: visuals,
            placements: placements
        )
    }

    private func extractWikiLabels(fromLinePrefix prefix: String, in markdown: String) -> [String] {
        guard let line = markdown.components(separatedBy: .newlines).first(where: { $0.hasPrefix(prefix) }),
              let regex = try? NSRegularExpression(pattern: #"\[\[[^|\]]+\|([^\]]+)\]\]"#) else {
            return []
        }
        return regex.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: line) else { return nil }
            return String(line[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func extractSection(title: String, from text: String) -> String {
        guard let startRange = text.range(of: title) else { return "" }
        let after = text[startRange.upperBound...]
        if let nextHeader = after.range(of: "\n## ") {
            return String(after[..<nextHeader.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(after).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func slugify(_ name: String) -> String {
        name.replacingOccurrences(of: #"[<>:"/\\|?*]"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
