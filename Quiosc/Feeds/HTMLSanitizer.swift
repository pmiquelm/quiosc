import Foundation

/// Allowlist sanitizer for the native reader. Used only on Guardian Open
/// Platform `body` and Ara's RSS `description` — the only bodies we store.
///
/// Keeps: p a em strong b i blockquote h2 ul ol li br img.
/// Drops script/iframe/object/embed/style (with their content), every
/// attribute except `href` on `a` and `src`/`alt` on `img`, and any
/// `href`/`src` that is not https. Other tags are unwrapped (text kept).
enum HTMLSanitizer {
    static let allowedTags: Set<String> = ["p", "a", "em", "strong", "b", "i", "blockquote", "h2", "ul", "ol", "li", "br", "img"]
    static let voidTags: Set<String> = ["br", "img"]
    static let droppedWithContent: Set<String> = [
        "script", "style", "iframe", "object", "embed", "noscript", "template", "svg",
        "video", "audio", "canvas", "form", "button", "select", "textarea", "head", "title",
    ]
    /// Unwrapped tags that separate words, so "<div>a</div><div>b</div>" does not become "ab".
    private static let blockish: Set<String> = ["div", "section", "article", "figure", "figcaption", "h1", "h3", "h4", "h5", "h6", "table", "tr", "td", "aside", "header", "footer"]

    /// Sanitized HTML, or nil when no readable text is left (the caller then
    /// falls through to the in-app web view instead of a blank page).
    static func sanitize(_ html: String) -> String? {
        let out = clean(html)
        return hasReadableText(out) ? out : nil
    }

    static func hasReadableText(_ html: String) -> Bool {
        !HTMLText.plainText(fromHTML: html).isEmpty
    }

    static func clean(_ html: String) -> String {
        var out = ""
        var dropping: String?
        var dropDepth = 0
        var i = html.startIndex

        while i < html.endIndex {
            let c = html[i]
            guard c == "<" else {
                if dropping == nil { out.append(c == ">" ? "&gt;" : String(c)) }
                i = html.index(after: i)
                continue
            }
            if html[i...].hasPrefix("<!--") {
                i = html.range(of: "-->", range: i..<html.endIndex)?.upperBound ?? html.endIndex
                continue
            }
            guard let close = html[i...].firstIndex(of: ">") else {
                if dropping == nil { out += "&lt;" }
                i = html.index(after: i)
                continue
            }
            let inner = html[html.index(after: i)..<close]
            i = html.index(after: close)
            guard let tag = Tag(parsing: inner) else { continue }

            if let d = dropping {
                if tag.name == d {
                    if tag.isClosing {
                        dropDepth -= 1
                        if dropDepth == 0 { dropping = nil }
                    } else if !tag.isSelfClosing {
                        dropDepth += 1
                    }
                }
                continue
            }
            if droppedWithContent.contains(tag.name) {
                if !tag.isClosing && !tag.isSelfClosing {
                    dropping = tag.name
                    dropDepth = 1
                }
                continue
            }
            guard allowedTags.contains(tag.name) else {
                if blockish.contains(tag.name) { out += " " }
                continue
            }
            if tag.isClosing {
                if !voidTags.contains(tag.name) { out += "</\(tag.name)>" }
                continue
            }
            out += render(tag)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func render(_ tag: Tag) -> String {
        switch tag.name {
        case "a":
            if let href = tag.attributes["href"].flatMap(safeURL) {
                return "<a href=\"\(escapeAttribute(href))\">"
            }
            return "<a>"
        case "img":
            guard let src = tag.attributes["src"].flatMap(safeURL) else { return "" }
            let alt = tag.attributes["alt"].map { " alt=\"\(escapeAttribute(HTMLText.decodeEntities($0)))\"" } ?? ""
            return "<img src=\"\(escapeAttribute(src))\"\(alt)>"
        default:
            return "<\(tag.name)>"
        }
    }

    /// https only. Anything else (http, javascript:, data:, relative) is dropped.
    static func safeURL(_ raw: String) -> String? {
        let value = HTMLText.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url.absoluteString
    }

    private static func escapeAttribute(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    struct Tag {
        var name: String
        var isClosing: Bool
        var isSelfClosing: Bool
        var attributes: [String: String]

        private static let attributePattern = try! NSRegularExpression(
            pattern: "([a-zA-Z_:][-a-zA-Z0-9_:.]*)\\s*(?:=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+)))?"
        )

        init?(parsing inner: Substring) {
            var s = Substring(inner.trimmingCharacters(in: .whitespacesAndNewlines))
            isClosing = s.hasPrefix("/")
            if isClosing { s = s.dropFirst() }
            isSelfClosing = s.hasSuffix("/")
            if isSelfClosing { s = s.dropLast() }
            let nameChars = s.prefix { $0.isLetter || $0.isNumber }
            guard !nameChars.isEmpty, nameChars.first?.isLetter == true else { return nil }
            name = nameChars.lowercased()

            var attrs: [String: String] = [:]
            let rest = String(s.dropFirst(nameChars.count))
            let ns = rest as NSString
            for m in Self.attributePattern.matches(in: rest, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: m.range(at: 1)).lowercased()
                var value = ""
                for g in 2...4 where m.range(at: g).location != NSNotFound {
                    value = ns.substring(with: m.range(at: g))
                    break
                }
                attrs[key] = value
            }
            attributes = attrs
        }
    }
}
