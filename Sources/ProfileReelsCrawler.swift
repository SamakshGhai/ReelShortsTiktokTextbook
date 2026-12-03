import Foundation

final class ProfileReelsCrawler {
    private let sessionCookie: String

    init(sessionCookie: String) {
        self.sessionCookie = sessionCookie.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func fetchRecentReelURLs(for handle: String, limit: Int = 25) async throws -> [URL] {
        let cleanHandle = handle.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHandle.isEmpty,
              let profileURL = URL(string: "https://www.instagram.com/\(cleanHandle)/reels/") else {
            return []
        }

        var request = URLRequest(url: profileURL)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        if !sessionCookie.isEmpty {
            request.setValue("sessionid=\(sessionCookie);", forHTTPHeaderField: "Cookie")
        }

        let (data, _) = try await URLSession.shared.data(for: request)
        let html = String(data: data, encoding: .utf8) ?? ""

        let pattern = #"/reel/([A-Za-z0-9_-]+)/"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(html.startIndex..., in: html)

        var seen = Set<String>()
        var urls: [URL] = []

        regex.enumerateMatches(in: html, range: range) { match, _, stop in
            guard let match, match.numberOfRanges > 1,
                  let codeRange = Range(match.range(at: 1), in: html) else { return }
            let code = String(html[codeRange])
            if !seen.contains(code), let url = URL(string: "https://www.instagram.com/reel/\(code)/") {
                seen.insert(code)
                urls.append(url)
                if urls.count >= limit {
                    stop.pointee = true
                }
            }
        }
        return urls
    }
}
