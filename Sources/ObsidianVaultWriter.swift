import Foundation

struct ProcessedReelNote {
    let shortcode: String
    let url: String
    let account: String
    let caption: String
    let transcript: String
    let visualNotes: String
    let destination: String
    let mediaType: String
    let postDate: String
}

final class ObsidianVaultWriter {
    static let defaultTextbookName = "Reel-Textbook"
    private let bookmarkKey = "obsidian_vault_bookmark"

    private static let taxonomy: [(category: String, subcategories: [(name: String, patterns: [String])])] = [
        ("01 - AI Models & Foundation Labs", [
            ("LLMs & Reasoning", [#"\b(claude|gpt-?[45o]|o1|o3|gemini|deepseek|qwen|llama|mistral|grok|sonnet|opus|haiku|reasoning|chain[- ]of[- ]thought|context window)\b"#]),
            ("Open-Weight & Fine-Tuning", [#"\b(open[- ]weight|open[- ]source model|hugging\s?face|fine[- ]tun|lora|qlora|distill|gguf|quantiz|safetensors|weights)\b"#]),
            ("Benchmarks, Pricing & APIs", [#"\b(benchmark|eval|leaderboard|arena|token|api key|openrouter|groq|together ai|rate limit|latency|cost per million)\b"#]),
            ("Multimodal & Vision Models", [#"\b(multimodal|vision model|vlm|ocr|document parsing|pdf to|image understanding|smolvlm|florence|colpali)\b"#])
        ]),
        ("02 - AI Harnesses, Agents & Coding", [
            ("Claude Code & CLI Harnesses", [#"\b(claude code|codex cli|aider|cline|roo code|opencode|terminal agent|cli agent|harness|claude\.md|skills?\.md)\b"#]),
            ("Autonomous Agents & Frameworks", [#"\b(ai agent|multi[- ]agent|agentic|langgraph|crewai|autogen|pydantic ai|swarm|subagent|orchestrat|devin|manus|openclaw)\b"#]),
            ("MCP, Tool Use & Memory", [#"\b(mcp|model context protocol|function calling|tool use|rag|vector db|embedding|chromadb|pinecone|qdrant|graphrag|agent memory|mem0)\b"#]),
            ("AI IDEs & Vibe Coding", [#"\b(cursor|windsurf|vibe cod|antigravity|replit|lovable|bolt\.new|v0\.dev|copilot|zed|ide)\b"#])
        ]),
        ("03 - AI Workflows & Automation", [
            ("n8n, Make & Zapier Pipelines", [#"\b(n8n|make\.com|zapier|activepieces|workflow automation|webhook|trigger|node)\b"#]),
            ("Prompt Engineering & Evals", [#"\b(system prompt|prompt engineer|xml tag|few[- ]shot|structured output|json schema|jailbreak|meta[- ]prompt)\b"#]),
            ("Browser & OS Automation", [#"\b(playwright|puppeteer|selenium|browser[- ]use|computer use|stagehand|headless|scrape|automate browser|applescript|autohotkey)\b"#]),
            ("Business & Lead-Gen Workflows", [#"\b(lead gen|cold email|outreach|crm|off[- ]market|real estate|client acquisition|apollo|clay\.com|enrich)\b"#])
        ]),
        ("04 - Generative Media & Content", [
            ("AI Video Generation", [#"\b(sora|runway|kling|veo|wan\s?2|luma|hailuo|minimax|pika|hunyuan|image[- ]to[- ]video|text[- ]to[- ]video|lip[- ]sync|heygen)\b"#]),
            ("Image Gen & ComfyUI", [#"\b(comfyui|flux|midjourney|stable diffusion|controlnet|inpaint|upscal|nano banana|gpt image|ideogram|recraft)\b"#]),
            ("Voice, Audio & Music AI", [#"\b(elevenlabs|whisper|tts|text[- ]to[- ]speech|voice clon|suno|udio|kokoro|f5-tts|diarization|speech[- ]to[- ]text)\b"#]),
            ("Viral Hooks & Content Systems", [#"\b(hook|viral|retention|faceless|carousel|content system|algorithm|b-roll|editing workflow|capcut)\b"#])
        ]),
        ("05 - Full-Stack, Data & SaaS", [
            ("Frontend, UI & Design Systems", [#"\b(react|next\.js|tailwind|shadcn|three\.js|webgl|framer motion|css|ui/ux|design system|component|figma)\b"#]),
            ("Backend, APIs & Databases", [#"\b(postgres|supabase|firebase|sqlite|redis|fastapi|node\.js|docker|kubernetes|graphql|rest api|serverless|cloudflare worker)\b"#]),
            ("Scraping, Data & Analytics", [#"\b(web scrap|firecrawl|crawl4ai|apify|dataset|pandas|sql|duckdb|analytics|dashboard|etl)\b"#]),
            ("SaaS Growth, Credits & Monetization", [#"\b(saas|startup credit|mvp|stripe|bootstrapped|mrr|arr|yc|y combinator|pricing tier|landing page|conversion)\b"#])
        ]),
        ("06 - Hardware & Local Inference", [
            ("GPUs, Unified Memory & Mini PCs", [#"\b(rtx|gpu|vram|unified memory|shared memory|mac studio|m[1-4] max|m[1-4] ultra|ryzen ai|strix halo|dgx|spark|mini pc|3090|4090|5090)\b"#]),
            ("Local Runtimes (Ollama, vLLM, llama.cpp)", [#"\b(ollama|llama\.cpp|vllm|lm studio|mlx|exllamav2|local llm|run locally|offline ai|on-device)\b"#]),
            ("Free Cloud Compute & TPUs", [#"\b(colab|kaggle|tpu|free gpu|free compute|modal|runpod|vast\.ai|lambda labs|330 gb)\b"#]),
            ("Robotics, Edge & IoT", [#"\b(robot|humanoid|raspberry pi|arduino|esp32|jetson|drone|lidar|sensor|3d print|embedded)\b"#])
        ]),
        ("07 - Security, Privacy & OSINT", [
            ("OSINT & Recon Tools", [#"\b(osint|recon|shodan|maltego|geolocation|metadata|exif|dork|google dork|investigat|public record|whois)\b"#]),
            ("AppSec, Pentesting & Vulns", [#"\b(pentest|vulnerabilit|exploit|cve|xss|sql injection|burp suite|kali|reverse engineer|prompt injection|red team)\b"#]),
            ("Privacy, OpSec & Self-Hosting", [#"\b(privacy|opsec|self[- ]host|wireguard|tailscale|vpn|tor|degoogle|grapheneos|encrypted|zero[- ]knowledge|homelab)\b"#])
        ]),
        ("08 - Tech News, Macro & Commentary", [
            ("Industry News & Policy", [#"\b(regulation|congress|government|lawsuit|copyright|antitrust|openai|anthropic|nvidia|meta|google|microsoft|acquisition)\b"#]),
            ("Career, Startups & Strategy", [#"\b(career|resume|interview|software engineer|junior dev|founder|venture capital|vc|equity|productivity)\b"#])
        ])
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
    func write(note: ProcessedReelNote) throws -> String {
        guard let vaultURL = resolveVaultURL() else {
            throw NSError(
                domain: "ObsidianVaultWriter",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Obsidian vault folder is not linked."]
            )
        }
        return try saveReel(
            vaultURL: vaultURL,
            shortcode: note.shortcode,
            reelURL: note.url,
            caption: note.caption,
            transcript: note.transcript,
            visualNotes: note.visualNotes,
            destination: note.destination,
            account: note.account
        )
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
        let rawHead = !transcript.isEmpty ? transcript : (!caption.isEmpty ? caption : (!visualNotes.isEmpty ? visualNotes : cleanCode))
        let firstSentence = rawHead.components(separatedBy: ".").first?
            .components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? cleanCode
        let headline = String((firstSentence.isEmpty ? cleanCode : firstSentence).prefix(95))
        let trigger = extractDMTrigger(caption: caption, transcript: transcript)

        let entry = IndexedEntry(
            shortcode: cleanCode,
            url: reelURL,
            account: account,
            headline: headline,
            trigger: trigger,
            transcript: transcript.trimmingCharacters(in: .whitespacesAndNewlines),
            visuals: visualNotes.trimmingCharacters(in: .whitespacesAndNewlines),
            placements: classifyEntry(headline: headline, caption: caption, transcript: transcript, visuals: visualNotes)
        )

        let entryFile = entriesDir.appendingPathComponent("\(cleanCode).md")
        try renderEntryMarkdown(entry, vaultPrefix: textbookPrefix).write(to: entryFile, atomically: true, encoding: .utf8)
        try rebuildTextbookIndexes(textbookDir: textbookDir, vaultPrefix: textbookPrefix)

        let primary = entry.placements.first
        return "\(textbookPrefix)/Chapters/\(primary?.cat ?? "08 - Tech News, Macro & Commentary")/\(primary?.subcat ?? "Industry News & Policy")"
    }

    // MARK: - Classification & Parsing

    private func resolveTextbookPrefix(destination: String) -> String {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare("Auto-Detect") == .orderedSame || trimmed.caseInsensitiveCompare("My Saves") == .orderedSame {
            return Self.defaultTextbookName
        }
        return "\(Self.defaultTextbookName)-\(slugify(trimmed))"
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

    private func classifyEntry(headline: String, caption: String, transcript: String, visuals: String) -> [(cat: String, subcat: String)] {
        let blob = [headline, caption, transcript, String(visuals.prefix(600))]
            .joined(separator: " ")
            .lowercased()

        var scored: [(hits: Int, cat: String, subcat: String)] = []
        let fullRange = NSRange(blob.startIndex..., in: blob)

        for (cat, subcats) in Self.taxonomy {
            for (subcat, patterns) in subcats {
                var hits = 0
                for pat in patterns {
                    if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                        hits += regex.numberOfMatches(in: blob, range: fullRange)
                    }
                }
                if hits > 0 { scored.append((hits, cat, subcat)) }
            }
        }

        scored.sort { $0.hits > $1.hits }

        var placements: [(cat: String, subcat: String)] = []
        var seenCats = Set<String>()

        for (idx, item) in scored.enumerated() {
            if idx == 0 {
                placements.append((item.cat, item.subcat))
                seenCats.insert(item.cat)
            } else if item.hits >= 2 && !seenCats.contains(item.cat) && placements.count < 3 {
                placements.append((item.cat, item.subcat))
                seenCats.insert(item.cat)
            }
        }

        if placements.isEmpty {
            placements.append(("08 - Tech News, Macro & Commentary", "Industry News & Policy"))
        }
        return placements
    }

    // MARK: - Markdown Rendering & Index Rebuilder

    private func renderEntryMarkdown(_ entry: IndexedEntry, vaultPrefix: String) -> String {
        let catLinks = entry.placements.map { "\"[[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.cat))|\($0.cat)]]\"" }
        let subcatLinks = entry.placements.map { "\"[[\(vaultPrefix)/Chapters/\(slugify($0.cat))/\(slugify($0.subcat))|\($0.subcat)]]\"" }
        let tags = Array(Set(entry.placements.map { placement -> String in
            let cPart = placement.cat.components(separatedBy: " - ").last?.lowercased().replacingOccurrences(of: " ", with: "-") ?? "general"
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
            "## Spoken Transcript (Whisper)",
            entry.transcript.isEmpty ? "_No transcript extracted._" : entry.transcript,
            "",
            "## On-Screen Visuals & UI (Vision OCR)",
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
               let parsed = parseStoredEntry(markdown: text, fallbackCode: file.deletingPathExtension().lastPathComponent) {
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
            "# Mobile Saved Reels & Carousels — Multi-Indexed Textbook",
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
                    let rawSnippet = (!e.transcript.isEmpty && !e.transcript.hasPrefix("_No ")) ? e.transcript : e.visuals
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

    private func parseStoredEntry(markdown: String, fallbackCode: String) -> IndexedEntry? {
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

        let transcript = extractSection(title: "## Spoken Transcript (Whisper)", from: markdown)
        let visuals = extractSection(title: "## On-Screen Visuals & UI (Vision OCR)", from: markdown)
        let placements = classifyEntry(headline: headline, caption: "", transcript: transcript, visuals: visuals)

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
