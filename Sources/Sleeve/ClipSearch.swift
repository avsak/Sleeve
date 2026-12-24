import Foundation

enum ClipKind {
    case text, code, json, email, link(URL), color(UInt32)

    init(_ text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#"), [4, 7].contains(s.utf8.count),
           s.dropFirst().allSatisfy(\.isHexDigit) {
            let digits = s.count == 4 ? s.dropFirst().map { "\($0)\($0)" }.joined() : String(s.dropFirst())
            if let rgb = UInt32(digits, radix: 16) { self = .color(rgb); return }
        }
        if s.first == "{" || s.first == "[", Self.jsonObject(s) != nil {
            self = .json
        } else if s.utf8.count < 8192, !s.contains(where: \.isWhitespace),
                  let url = URL(string: s), let scheme = url.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), url.host?.isEmpty == false {
            self = .link(url)
        } else if s.utf8.count < 320, s.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil {
            self = .email
        } else if s.range(of: #"^(func |def |class |import |let |var |const |git |SELECT |#!/)|=>|\{\s*\n"#,
                          options: [.regularExpression, .caseInsensitive]) != nil {
            self = .code
        } else {
            self = .text
        }
    }

    private static func jsonObject(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    static func formattedJSON(_ text: String) -> String? {
        guard let object = jsonObject(text),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    var symbol: String {
        switch self {
        case .text: return "doc.text"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .json: return "curlybraces"
        case .link: return "link"
        case .email: return "envelope"
        case .color: return "paintpalette"
        }
    }
}

struct ClipMatch: Identifiable {
    let item: ClipItem
    var id: UUID { item.id }
    let ranges: [Range<String.Index>]

    init?(_ item: ClipItem, query: String) {
        self.item = item
        let text = item.text
        if query.isEmpty { ranges = []; return }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if let match = text.range(of: query, options: options) {
            ranges = [match]
            return
        }
        // Keep fuzzy matches local so unrelated letters across a long log don't qualify.
        guard query.count <= 64 else { return nil }
        var found: [Range<String.Index>] = []
        var cursor = text.startIndex
        for char in query {
            let end = found.isEmpty ? text.endIndex : text.index(cursor, offsetBy: 16, limitedBy: text.endIndex) ?? text.endIndex
            guard let r = text.range(of: String(char), options: options, range: cursor..<end) else { return nil }
            found.append(r)
            cursor = r.upperBound
        }
        ranges = found
    }
}
