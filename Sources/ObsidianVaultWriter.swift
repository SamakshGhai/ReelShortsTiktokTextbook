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

    // Exact 8-chapter, 30-subchapter taxonomy from compile_obsidian_textbook.py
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

    // MARK: - Vault Bookmark Persistence (Required by ReelTextbookApp.swift)

    func saveVaultBookmark(url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let bookmarkData = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey)
    }

    func resolveVaultURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return nil
        }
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

    // MARK: - Note Writing API (Required by ReelTextbookApp.swift)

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
        defer {
            if accessGranted {
                vaultURL.stopAccessingSecurityScopedResource()
            }
        }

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

        let entry = IndexedEntry
