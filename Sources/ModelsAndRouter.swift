import Foundation

enum DestinationTarget: String, Codable, CaseIterable, Identifiable {
    case mySaves = "My Saves"
    case personA = "Person A"
    case personB = "Person B Compilation"
    case autoDetect = "Auto-Detect"

    var id: String { rawValue }
}

enum BatchThreshold: Int, Codable, CaseIterable, Identifiable {
    case now = 1
    case ten = 10
    case hundred = 100

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .now: return "Run Now (1)"
        case .ten: return "Wait for 10"
        case .hundred: return "Wait for 100"
        }
    }
}

struct QueuedReelItem: Codable, Identifiable {
    let id: UUID
    let url: URL
    let sourceLabel: String
    var destination: DestinationTarget
    let addedAt: Date

    init(url: URL, sourceLabel: String = "Reel", destination: DestinationTarget = .autoDetect) {
        self.id = UUID()
        self.url = url
        self.sourceLabel = sourceLabel
        self.destination = destination
        self.addedAt = Date()
    }
}

struct AnalyzedReelNote {
    let title: String
    let chapterFolder: String
    let creatorHandle: String?
    let summary: String
    let keyTakeaways: [String]
    let transcriptExcerpt: String
    let sourceURL: URL
    let destination: DestinationTarget
}

final class TextbookRouter {
    static let chapterMap: [(keywords: [String], folder: String)] = [
        (["llm", "gpt", "claude", "gemini", "deepseek", "model", "weights", "benchmark"], "01 - AI Models & Foundation Labs"),
        (["agent", "cursor", "windsurf", "claude code", "mcp", "coding", "harness", "ide"], "02 - AI Harnesses, Agents & Coding"),
        (["workflow", "n8n", "make", "zapier", "automation", "pipeline", "telegram", "obsidian"], "03 - AI Workflows & Automation"),
        (["video", "image", "midjourney", "sora", "veo", "kling", "voice", "elevenlabs", "content"], "04 - Generative Media & Content"),
        (["saas", "database", "supabase", "postgres", "nextjs", "react", "api", "stripe", "deploy"], "05 - Full-Stack, Data & SaaS"),
        (["mlx", "gpu", "vram", "unified memory", "local", "ollama", "quantization", "iphone", "mac"], "06 - Hardware & Local Inference"),
        (["security", "privacy", "osint", "encryption", "auth", "oauth", "token", "breach"], "07 - Security, Privacy & OSINT")
    ]

    static func classifyChapter(from text: String) -> String {
        let lower = text.lowercased()
        for entry in chapterMap {
            if entry.keywords.contains(where: { lower.contains($0) }) {
                return entry.folder
            }
        }
        return "08 - Tech News, Macro & Community"
    }
}
