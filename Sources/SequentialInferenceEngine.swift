import Foundation

struct ResolvedResource: Hashable {
    let title: String
    let kind: String
    let urlString: String
    let summary: String
}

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

        var cleanVisualLines: [String] = []
        var rawResourceCandidates: [(name: String, kind: String)] = []

        for line in media.visualDescription.components(separatedBy: CharacterSet.newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = trimmed.uppercased()
            if upper.hasPrefix("CATEGORY:") || upper.hasPrefix("SUBCATEGORY:") {
                continue
            } else if upper.hasPrefix("RESOURCES:") {
                let rawList = String(trimmed.dropFirst(10)).trimmingCharacters(in: .whitespacesAndNewlines)
                if rawList.lowercased() != "none" && !rawList.isEmpty {
                    rawResourceCandidates.append(contentsOf: parseVLMResources(rawList))
                }
            } else if upper.hasPrefix("VISUALS:") {
                let rest = String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { cleanVisualLines.append(rest) }
            } else if !trimmed.isEmpty {
                cleanVisualLines.append(trimmed)
            }
        }

        let cleanVisuals = cleanVisualLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let fullCorpus = [media.caption, media.transcript, cleanVisuals].joined(separator: "\n")

        let regexCandidates = extractPatternCandidates(from: fullCorpus)
        var mergedCandidates: [(name: String, kind: String)] = []
        var seenNames = Set<String>()

        for item in (rawResourceCandidates + regexCandidates) {
            let key = item.name.lowercased()
            guard key.count >= 2, !seenNames.contains(key) else { continue }
            seenNames.insert(key)
            mergedCandidates.append(item)
        }

        let resolvedResources = await resolveAllResources(Array(mergedCandidates.prefix(5)))

        let title = deriveTitle(
            caption: media.caption,
            transcript: media.transcript,
            visuals: cleanVisuals,
            shortcode: media.shortcode
        )

        let prioritizedSources = media.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? [cleanVisuals, media.caption]
            : [media.caption, media.transcript, cleanVisuals]

        let combined = prioritizedSources.filter { !$0.isEmpty }.joined(separator: " ")
        let sentences = combined
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 20 && $0.count <= 240 && !$0.hasPrefix("### ") }

        let unique = Array(NSOrderedSet(array: sentences)).compactMap { $0 as? String }
        var takeaways = unique.isEmpty
            ? ["Captured from Instagram Reel (@\(creator)) via \(SmolVLM2Engine.shared.selectedModel.displayName)."]
            : Array(unique.prefix(4))

        // Append auto-resolved GitHub repos, tools, apps, books, and references directly into Key Takeaways
        for res in resolvedResources {
            takeaways.append("[\(res.title)](\(res.urlString)) (`\(res.kind)`) — \(res.summary)")
        }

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

    // MARK: - Universal Resource & Reference Extraction + Auto-Lookup

    private func parseVLMResources(_ raw: String) -> [(name: String, kind: String)] {
        raw.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.lowercased() != "none" }
            .compactMap { entry in
                if let openParen = entry.lastIndex(of: "("),
                   let closeParen = entry.lastIndex(of: ")"),
                   openParen < closeParen {
                    let name = String(entry[..<openParen]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let kindRaw = String(entry[entry.index(after: openParen)..<closeParen])
                        .replacingOccurrences(of: "type:", with: "", options: .caseInsensitive)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return name.isEmpty ? nil : (name, kindRaw.isEmpty ? "resource" : kindRaw)
                }
                return (entry, "resource")
            }
    }

    private func extractPatternCandidates(from text: String) -> [(name: String, kind: String)] {
        var found: [(String, String)] = []

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url,
                   let host = url.host?.lowercased(),
                   !host.contains("instagram.com"),
                   !host.contains("cdninstagram.com") {
                    found.append((url.absoluteString, "website"))
                }
            }
        }

        let repoPattern = #"(?:github\.com/)?([A-Za-z0-9_-]+/[A-Za-z0-9_.-]+)"#
        if let regex = try? NSRegularExpression(pattern: repoPattern) {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                if let r = Range(match.range(at: 1), in: text) {
                    let slug = String(text[r])
                    let parts = slug.split(separator: "/")
                    if parts.count == 2,
                       parts[0].count >= 2,
                       parts[1].count >= 2,
                       !slug.lowercased().hasPrefix("reel/"),
                       !slug.lowercased().hasPrefix("http") {
                        found.append((slug, "github"))
                    }
                }
            }
        }

        return found
    }

    private func resolveAllResources(_ candidates: [(name: String, kind: String)]) async -> [ResolvedResource] {
        guard !candidates.isEmpty else { return [] }
        return await withTaskGroup(of: ResolvedResource?.self) { group in
            for candidate in candidates {
                group.addTask {
                    await self.lookupSingleResource(name: candidate.name, kind: candidate.kind)
                }
            }
            var results: [ResolvedResource] = []
            for await item in group {
                if let item { results.append(item) }
            }
            return results
        }
    }

    private func lookupSingleResource(name: String, kind: String) async -> ResolvedResource? {
        let cleanName = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'-"))
        guard !cleanName.isEmpty else { return nil }

        if cleanName.lowercased().hasPrefix("http://") || cleanName.lowercased().hasPrefix("https://") {
            return ResolvedResource(
                title: cleanName,
                kind: "Direct Link",
                urlString: cleanName,
                summary: "Referenced directly in video text or caption."
            )
        }

        let lowerKind = kind.lowercased()
        if lowerKind.contains("github") || lowerKind.contains("repo") || cleanName.contains("/") {
            if let gh = await searchGitHubRepository(query: cleanName) {
                return gh
            }
        }

        if let wiki = await searchWikipediaReference(query: cleanName, kind: kind) {
            return wiki
        }

        if lowerKind.contains("tool") || lowerKind.contains("model") || lowerKind.contains("library") || lowerKind.contains("app") {
            if let gh = await searchGitHubRepository(query: cleanName) {
                return gh
            }
        }

        let encoded = cleanName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleanName
        return ResolvedResource(
            title: cleanName,
            kind: kind.capitalized,
            urlString: "https://duckduckgo.com/?q=\(encoded)",
            summary: "Referenced in video (\(kind)) — search link generated."
        )
    }

    private func searchGitHubRepository(query: String) async -> ResolvedResource? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://api.github.com/search/repositories?q=\(encoded)&per_page=1") else {
            return nil
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ReelTextbook-iOS", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]],
              let top = items.first,
              let fullName = top["full_name"] as? String,
              let htmlURL = top["html_url"] as? String else {
            return nil
        }

        let desc = (top["description"] as? String) ?? "GitHub repository"
        let stars = (top["stargazers_count"] as? Int) ?? 0
        let starText = stars > 0 ? " (\(stars.formatted()) ★)" : ""

        return ResolvedResource(
            title: "\(fullName)\(starText)",
            kind: "GitHub Repo",
            urlString: htmlURL,
            summary: desc
        )
    }

    private func searchWikipediaReference(query: String, kind: String) async -> ResolvedResource? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://en.wikipedia.org/w/api.php?action=opensearch&search=\(encoded)&limit=1&namespace=0&format=json") else {
            return nil
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("ReelTextbook-iOS/1.0", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
              arr.count >= 4,
              let titles = arr[1] as? [String],
              let descriptions = arr[2] as? [String],
              let urls = arr[3] as? [String],
              let title = titles.first,
              let pageURL = urls.first,
              !title.isEmpty else {
            return nil
        }

        let qLower = query.lowercased()
        let tLower = title.lowercased()
        guard tLower.contains(qLower) || qLower.contains(tLower) else {
            return nil
        }

        let summary = descriptions.first ?? "Reference entry for \(title)"
        return ResolvedResource(
            title: title,
            kind: kind.capitalized,
            urlString: pageURL,
            summary: summary.isEmpty ? "Verified reference page." : summary
        )
    }

    private func deriveTitle(
        caption: String,
        transcript: String,
        visuals: String,
        shortcode: String
    ) -> String {
        let candidates = [caption, transcript, visuals]
        let rawTitle = candidates
            .flatMap { $0.components(separatedBy: CharacterSet(charactersIn: ".!?\n")) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { $0.count > 6 && !$0.hasPrefix("### ") })
            ?? "Instagram Reel \(shortcode)"

        let words = rawTitle
            .split(separator: " ")
            .prefix(10)
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? "Instagram Reel \(shortcode)" : joined
    }
}
