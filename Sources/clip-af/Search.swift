import Foundation

// ----------------------------------------------------------------------------- search query (pure)

/// What a row is, for the `image:` / `file:` / `text:` / `link:` / `snippet:` filters. A link and
/// a snippet are also text. Rows from the AI tab are none of these, so a type filter drops them.
enum RowKind {
    case text, image, file, link, snippet
}

/// A search box string, split into plain words, type filters and a time window.
///
///   image:            only images (also `img:`, `images:`); `file:`, `text:`, `link:`, `snippet:` alike
///   image:shot        an image whose text has "shot" (the filter and a word in one token)
///   >1h  >1h ago      copied more than an hour ago   (m, h, d, w; also min, hr, day, week...)
///   <2d  <2d ago      copied in the last two days
///   today  yesterday  copied on that calendar day
///   "today"           the literal word, not the day filter
///
/// Several type filters widen each other (`image: file:` is either); every other part narrows.
struct SearchQuery: Equatable {
    var words: [String] = []
    var kinds: Set<RowKind> = []
    var after: Date? = nil       // newer than or at this moment
    var before: Date? = nil      // older than this moment

    var isEmpty: Bool { words.isEmpty && kinds.isEmpty && after == nil && before == nil }

    static let kindAliases: [String: RowKind] = [
        "text": .text, "txt": .text,
        "image": .image, "images": .image, "img": .image, "pic": .image,
        "file": .file, "files": .file,
        "link": .link, "links": .link, "url": .link,
        "snippet": .snippet, "snippets": .snippet, "pin": .snippet, "pinned": .snippet,
    ]
    static let unitSeconds: [String: Double] = [
        "s": 1, "sec": 1, "secs": 1,
        "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
        "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600,
        "d": 86400, "day": 86400, "days": 86400,
        "w": 604800, "wk": 604800, "wks": 604800, "week": 604800, "weeks": 604800,
    ]

    static func parse(_ raw: String, now: Date, calendar: Calendar = .current) -> SearchQuery {
        var q = SearchQuery()
        // "> 1h" and "< 2 days" are the same as ">1h" and "<2days".
        let joined = raw.lowercased()
            .replacingOccurrences(of: #"([<>])\s+(?=\d)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"([<>]\d+)\s+(?=[a-z])"#, with: "$1", options: .regularExpression)
        let tokens = joined.split(separator: " ").map(String.init)
        var lastWasAge = false
        for token in tokens {
            let afterAge = lastWasAge
            lastWasAge = false
            if token == "ago" && afterAge {
                continue   // ">1h ago" reads the same as ">1h"
            } else if token.count >= 2 && token.hasPrefix("\"") && token.hasSuffix("\"") {
                q.words.append(String(token.dropFirst().dropLast()))
            } else if let colon = token.firstIndex(of: ":"), let kind = kindAliases[String(token[..<colon])] {
                q.kinds.insert(kind)
                let rest = String(token[token.index(after: colon)...])
                if !rest.isEmpty { q.words.append(rest) }
            } else if let (sign, seconds) = relativeAge(token) {
                let edge = now.addingTimeInterval(-seconds)
                if sign == ">" { q.before = min(q.before ?? edge, edge) } else { q.after = max(q.after ?? edge, edge) }
                lastWasAge = true
            } else if token == "today" || token == "yesterday" {
                let today = calendar.startOfDay(for: now)
                let start = token == "today" ? today : calendar.date(byAdding: .day, value: -1, to: today)!
                let end = calendar.date(byAdding: .day, value: 1, to: start)!
                q.after = max(q.after ?? start, start)
                q.before = min(q.before ?? end, end)
            } else {
                q.words.append(token)
            }
        }
        return q
    }

    /// ">1h" -> (">", 3600). Nil when the token is not a signed age.
    static func relativeAge(_ token: String) -> (Character, Double)? {
        guard let sign = token.first, sign == ">" || sign == "<" else { return nil }
        let body = token.dropFirst()
        let digits = body.prefix { $0.isNumber || $0 == "." }
        guard let n = Double(digits), let unit = unitSeconds[String(body.dropFirst(digits.count))] else { return nil }
        return (sign, n * unit)
    }

    static func kinds(of row: Row) -> Set<RowKind> {
        guard row.group == nil else { return [] }
        switch row.payload {
        case .image: return [.image]
        case .file, .files: return [.file]
        case .text(let text):
            var kinds: Set<RowKind> = [.text]
            if row.pinnedID != nil { kinds.insert(.snippet) }
            if isLink(text) { kinds.insert(.link) }
            return kinds
        }
    }

    /// A text that is one web address (scheme://... or www.), surrounding space ignored.
    static func isLink(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return false }
        if t.lowercased().hasPrefix("www.") { return true }
        guard let url = URL(string: t), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "ftp", "ssh", "file"].contains(scheme) && url.host != nil || scheme == "mailto"
    }

    func matches(_ row: Row) -> Bool {
        if !kinds.isEmpty && kinds.isDisjoint(with: Self.kinds(of: row)) { return false }
        if after != nil || before != nil {
            guard let date = row.date else { return false }
            if let after, date < after { return false }
            if let before, date >= before { return false }
        }
        guard !words.isEmpty else { return true }
        var hay = (row.title + " " + row.subtitle).lowercased()
        if case .text(let text) = row.payload { hay += " " + text.lowercased() }
        return words.allSatisfy { hay.contains($0) }
    }
}
