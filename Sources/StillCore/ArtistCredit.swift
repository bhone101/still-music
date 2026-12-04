import Foundation

public struct ArtistCredit: Identifiable, Sendable {
    public let id: String
    public let name: String

    private static let listSeparators = CharacterSet.newlines.union(CharacterSet(charactersIn: ";\0"))
    private static let inlineSeparators = try! NSRegularExpression(
        pattern: #"\s*,\s*|\s+(?:&|/|and|feat(?:uring)?\.?|ft\.?)\s+"#, options: .caseInsensitive)

    fileprivate static func parse(_ raw: String) -> [ArtistCredit] {
        // TagLib joins repeated ARTIST values with semicolons. Keep punctuation inside each value.
        let values = raw.components(separatedBy: listSeparators)
        let parts: [String]
        if values.count > 1 {
            parts = values
        } else {
            let credit = raw.replacingOccurrences(
                of: #"(?i)\s+[\[(]\s*(?:feat(?:uring)?\.?|ft\.?)\s+(.+)[\])]\s*$"#,
                with: " feat. $1", options: .regularExpression)
            let text = credit as NSString
            var start = 0
            var names: [String] = []
            for separator in inlineSeparators.matches(in: credit, range: NSRange(location: 0, length: text.length)) {
                names.append(text.substring(with: NSRange(location: start, length: separator.range.location - start)))
                start = NSMaxRange(separator.range)
            }
            names.append(text.substring(from: start))
            parts = names
        }
        var seen = Set<String>()
        var credits = parts.compactMap { part -> ArtistCredit? in
            let name = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let id = name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            guard !name.isEmpty, seen.insert(id).inserted else { return nil }
            return ArtistCredit(id: id, name: name)
        }
        if credits.isEmpty { credits = [ArtistCredit(id: "unknown artist", name: "Unknown artist")] }
        return credits
    }
}

public extension Track {
    var artistCredits: [ArtistCredit] { ArtistCredit.parse(artist) }
}
