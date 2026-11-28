import Foundation

/// Plain-text helpers for titles, standfirsts, and bylines.
enum HTMLText {
    private static let blockTag = try! NSRegularExpression(
        pattern: "</?(p|br|div|li|ul|ol|h[1-6]|blockquote|figure|figcaption|tr|td|section|article)\\b[^>]*>",
        options: [.caseInsensitive]
    )
    private static let anyTag = try! NSRegularExpression(pattern: "<[^>]*>")
    private static let whitespace = try! NSRegularExpression(pattern: "\\s+")

    /// Strips tags, decodes entities, collapses whitespace.
    static func plainText(fromHTML html: String) -> String {
        guard !html.isEmpty else { return "" }
        var s = replace(blockTag, in: html, with: " ")
        s = replace(anyTag, in: s, with: "")
        s = decodeEntities(s)
        return collapseWhitespace(s)
    }

    static func collapseWhitespace(_ s: String) -> String {
        replace(whitespace, in: s, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        out.reserveCapacity(s.utf8.count)
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<semi])
                if let replacement = entity(name) {
                    out += replacement
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(c)
            i = s.index(after: i)
        }
        return out
    }

    private static func entity(_ name: String) -> String? {
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            return UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        if name.hasPrefix("#") {
            return UInt32(name.dropFirst(), radix: 10).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        return named[name]
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "rsquo": "\u{2019}", "lsquo": "\u{2018}", "rdquo": "\u{201D}", "ldquo": "\u{201C}",
        "mdash": "\u{2014}", "ndash": "\u{2013}", "hellip": "\u{2026}", "middot": "\u{00B7}",
        "laquo": "\u{00AB}", "raquo": "\u{00BB}", "euro": "\u{20AC}", "pound": "\u{00A3}",
        "agrave": "à", "aacute": "á", "egrave": "è", "eacute": "é", "iacute": "í", "iuml": "ï",
        "ograve": "ò", "oacute": "ó", "uacute": "ú", "uuml": "ü", "ccedil": "ç", "ntilde": "ñ",
        "Agrave": "À", "Aacute": "Á", "Egrave": "È", "Eacute": "É", "Iacute": "Í", "Iuml": "Ï",
        "Ograve": "Ò", "Oacute": "Ó", "Uacute": "Ú", "Uuml": "Ü", "Ccedil": "Ç", "Ntilde": "Ñ",
    ]

    private static func replace(_ regex: NSRegularExpression, in s: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}

/// The 280-character cap, applied to every source so a feed that starts
/// shipping full text cannot silently fill the database.
enum Standfirst {
    static let maxLength = 280

    /// Trims on a word boundary and adds an ellipsis if cut. Result ≤ `max` characters.
    static func cap(_ text: String, max: Int = maxLength) -> String {
        let t = HTMLText.collapseWhitespace(text)
        guard t.count > max else { return t }
        var head = String(t.prefix(max - 1))
        if let space = head.lastIndex(where: { $0.isWhitespace }),
           head.distance(from: head.startIndex, to: space) > max / 2 {
            head = String(head[..<space])
        }
        while let last = head.last, last.isWhitespace || last.isPunctuation {
            head.removeLast()
        }
        return head + "…"
    }

    /// First sentence of plain text, capped.
    static func firstSentence(of text: String) -> String {
        let t = HTMLText.collapseWhitespace(text)
        var idx = t.startIndex
        while idx < t.endIndex {
            if ".!?".contains(t[idx]) {
                let next = t.index(after: idx)
                if next == t.endIndex || t[next] == " " {
                    return cap(String(t[...idx]))
                }
            }
            idx = t.index(after: idx)
        }
        return cap(t)
    }
}
