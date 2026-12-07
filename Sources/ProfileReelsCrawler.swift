import Foundation

final class ProfileReelsCrawler {
    static func normalizeHandle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://www.instagram.com/", with: "")
            .replacingOccurrences(of: "https://instagram.com/", with: "")
            .split(separator: "/")
            .first
            .map(String.init)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/@")) ?? ""
    }

    static func creatorReelsURL(for handle: String) -> URL? {
        let clean = normalizeHandle(handle)
        guard !clean.isEmpty else { return nil }
        return URL(string: "https://www.instagram.com/\(clean)/reels/")
    }
}
