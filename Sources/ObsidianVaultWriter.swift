import Foundation

final class ObsidianVaultWriter {
    private let bookmarkKey = "obsidian_vault_bookmark"

    func saveVaultBookmark(url: URL) throws {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    func resolveVaultURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    func write(note: AnalyzedReelNote) throws {
        guard let vaultURL = resolveVaultURL() else {
            throw NSError(domain: "ReelTextbook", code: 1, userInfo: [NSLocalizedDescriptionKey: "Obsidian vault folder is not linked yet."])
        }

        let didStart = vaultURL.startAccessingSecurityScopedResource()
        defer { if didStart { vaultURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let textbookRoot = vaultURL.appendingPathComponent("Instagram-Textbook", isDirectory: true)
        let timestamp = ISO8601DateFormatter().string(from: Date())

        let entryMarkdown = """
        
        ## \(note.title)
        - **Saved:** \(timestamp)
        - **Source:** \(note.sourceURL.absoluteString)
        - **Category:** \(note.chapterFolder)

        **Summary:** \(note.summary)

        \(note.keyTakeaways.map { "- \($0)" }.joined(separator: "\n"))
        \(note.transcriptExcerpt.isEmpty ? "" : "\n> **Transcript:** \(note.transcriptExcerpt)\n")
        ---
        """

        if note.destination == .personB, let handle = note.creatorHandle {
            let creatorsDir = textbookRoot.appendingPathComponent("Creators", isDirectory: true)
            try fm.createDirectory(at: creatorsDir, withIntermediateDirectories: true)
            let cleanHandle = handle.hasPrefix("@") ? handle : "@\(handle)"
            let creatorFile = creatorsDir.appendingPathComponent("\(cleanHandle).md")
            try appendOrCreateCreatorFile(at: creatorFile, handle: cleanHandle, title: note.title, body: entryMarkdown)
        } else {
            let chapterDir = textbookRoot
                .appendingPathComponent("Chapters", isDirectory: true)
                .appendingPathComponent(note.chapterFolder, isDirectory: true)
            try fm.createDirectory(at: chapterDir, withIntermediateDirectories: true)

            let targetFile = chapterDir.appendingPathComponent("00_Chapter_Notes.md")
            if fm.fileExists(atPath: targetFile.path) {
                let existing = (try? String(contentsOf: targetFile, encoding: .utf8)) ?? ""
                try (existing + entryMarkdown).write(to: targetFile, atomically: true, encoding: .utf8)
            } else {
                let header = "# \(note.chapterFolder)\n"
                try (header + entryMarkdown).write(to: targetFile, atomically: true, encoding: .utf8)
            }
        }
    }

    private func appendOrCreateCreatorFile(at fileURL: URL, handle: String, title: String, body: String) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path), var content = try? String(contentsOf: fileURL, encoding: .utf8) {
            if let tocMarkerRange = content.range(of: "## Entries") {
                content.insert(contentsOf: "- [[\(title)]]\n", at: tocMarkerRange.lowerBound)
            }
            content += body
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
        } else {
            let initial = """
            # \(handle) — Creator Compilation

            ## Table of Contents
            - [[\(title)]]

            ## Entries
            \(body)
            """
            try initial.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }
}
