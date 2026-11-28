import Foundation

/// Allowlist sanitizer for the native reader. Used on Guardian Open Platform
/// `body` and Ara's RSS `description` (the only bodies we store), and on the
/// Reader view of an open web page (never stored).
///
/// Keeps: p a em strong b i small sub sup blockquote h2 h3 h4 ul ol li br hr
/// img figure figcaption. h1 becomes h2; h5 and h6 become h4.
/// Drops script/iframe/object/embed/style (with their content), text marked
/// for screen readers only (`visually-hidden`, `sr-only`, `hidden`), every
/// attribute except `href` on `a` and `src`/`alt` on `img`, and any
/// `href`/`src` that is not https. Inside a figure, a photo credit
/// (class containing "credit") becomes `<small>`. Other tags are unwrapped
/// (text kept). Output tags are balanced, and empty elements are removed.
enum HTMLSanitizer {
    static let allowedTags: Set<String> = [
        "p", "a", "em", "strong", "b", "i", "small", "sub", "sup", "blockquote",
        "h2", "h3", "h4", "ul", "ol", "li", "br", "hr", "img", "figure", "figcaption",
    ]
    /// Heading levels folded into the three the reader styles.
    static let renamedTags: [String: String] = ["h1": "h2", "h5": "h4", "h6": "h4"]
    static let voidTags: Set<String> = ["br", "img", "hr"]
    static let droppedWithContent: Set<String> = [
        "script", "style", "iframe", "object", "embed", "noscript", "template", "svg",
        "video", "audio", "canvas", "form", "button", "select", "textarea", "head", "title",
    ]
    /// Unwrapped tags that separate words, so "<div>a</div><div>b</div>" does not become "ab".
    private static let blockish: Set<String> = ["div", "section", "article", "table", "tr", "td", "th", "aside", "header", "footer", "dl", "dt", "dd"]
    /// Opening one of these ends an open paragraph, as a browser does.
    private static let endsParagraph: Set<String> = [
        "p", "h2", "h3", "h4", "ul", "ol", "blockquote", "figure", "hr",
        "div", "section", "article", "table", "aside", "header", "footer", "dl",
    ]
    /// Class names sites use for text only screen readers should hear
    /// ("Image", "Credit…", "Advertisement").
    private static let screenReaderOnlyClasses: Set<String> = [
        "visually-hidden", "visuallyhidden", "sr-only", "screen-reader-text",
        "screen-reader-only", "a11y-hidden", "hidden-visually", "u-visually-hidden",
    ]
    private static let emptyElement = try! NSRegularExpression(
        pattern: #"<(p|h2|h3|h4|figure|figcaption|small|sub|sup|blockquote|ul|ol|li|em|strong|b|i|a)(?: [^>]*)?>(?:\s|<br>)*</\1>"#
    )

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
        /// Every element still open, with what to write when it closes
        /// ("" for an unwrapped tag).
        var open: [(name: String, close: String)] = []
        var i = html.startIndex

        func closeElements(through index: Int) {
            while open.count > index {
                out += open.removeLast().close
            }
        }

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
            guard let closeBracket = html[i...].firstIndex(of: ">") else {
                if dropping == nil { out += "&lt;" }
                i = html.index(after: i)
                continue
            }
            let inner = html[html.index(after: i)..<closeBracket]
            i = html.index(after: closeBracket)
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
            if droppedWithContent.contains(tag.name) || (!tag.isClosing && isScreenReaderOnly(tag)) {
                if !tag.isClosing && !tag.isSelfClosing && !voidTags.contains(tag.name) {
                    dropping = tag.name
                    dropDepth = 1
                }
                continue
            }

            let name = renamedTags[tag.name] ?? tag.name

            if tag.isClosing {
                if blockish.contains(name) { out += " " }
                if !voidTags.contains(name), let index = open.lastIndex(where: { $0.name == name }) {
                    closeElements(through: index)
                }
                continue
            }

            if endsParagraph.contains(name), let index = open.lastIndex(where: { $0.name == "p" }) {
                closeElements(through: index)
            }
            if name == "li", let index = open.lastIndex(where: { $0.name == "li" }),
               !open[(index + 1)...].contains(where: { $0.name == "ul" || $0.name == "ol" }) {
                closeElements(through: index)
            }

            let isVoid = voidTags.contains(name) || tag.isSelfClosing
            if !isVoid, isCredit(tag), open.contains(where: { $0.name == "figure" || $0.name == "figcaption" }) {
                out += " <small>"
                open.append((name: name, close: "</small>"))
                continue
            }
            guard allowedTags.contains(name) else {
                if blockish.contains(name) { out += " " }
                if !isVoid { open.append((name: name, close: "")) }
                continue
            }
            out += render(tag, as: name)
            if voidTags.contains(name) { continue }
            if tag.isSelfClosing {
                out += "</\(name)>"
            } else {
                open.append((name: name, close: "</\(name)>"))
            }
        }
        closeElements(through: 0)
        return removingEmptyElements(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func render(_ tag: Tag, as name: String) -> String {
        switch name {
        case "a":
            if let href = tag.attributes["href"].flatMap(safeURL) {
                return "<a href=\"\(escapeAttribute(href))\">"
            }
            return "<a>"
        case "img":
            guard let src = imageSource(tag) else { return "" }
            let alt = tag.attributes["alt"].map { " alt=\"\(escapeAttribute(HTMLText.decodeEntities($0)))\"" } ?? ""
            return "<img src=\"\(escapeAttribute(src))\"\(alt)>"
        default:
            return "<\(name)>"
        }
    }

    private static func classes(_ tag: Tag) -> [Substring] {
        (tag.attributes["class"] ?? "").lowercased().split(whereSeparator: \.isWhitespace)
    }

    static func isScreenReaderOnly(_ tag: Tag) -> Bool {
        if tag.attributes["hidden"] != nil { return true }
        return classes(tag).contains { screenReaderOnlyClasses.contains(String($0)) }
    }

    static func isCredit(_ tag: Tag) -> Bool {
        classes(tag).contains { $0.contains("credit") || $0.contains("copyright") }
    }

    /// An https `src` first. Lazy-loading pages leave `src` as a `data:`
    /// placeholder (dropped by `safeURL`); then the widest `srcset` candidate
    /// up to 1600 px, then the usual lazy-loading attributes.
    static func imageSource(_ tag: Tag) -> String? {
        if let src = tag.attributes["src"].flatMap(safeURL) { return src }
        if let set = tag.attributes["srcset"] ?? tag.attributes["data-srcset"],
           let best = bestCandidate(inSrcset: set) {
            return best
        }
        for key in ["data-src", "data-lazy-src", "data-original"] {
            if let url = tag.attributes[key].flatMap(safeURL) { return url }
        }
        return nil
    }

    private static let srcsetSeparator = try! NSRegularExpression(pattern: #",\s+"#)

    /// Candidates are split on a comma followed by a space: image CDNs put
    /// bare commas inside the URL itself (`width=1424,quality=80`).
    static func bestCandidate(inSrcset raw: String) -> String? {
        let value = HTMLText.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = value as NSString
        var parts: [String] = []
        var start = 0
        for match in srcsetSeparator.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: NSRange(location: start, length: match.range.location - start)))
            start = match.range.location + match.range.length
        }
        parts.append(ns.substring(from: start))

        var candidates: [(url: String, width: Int?)] = []
        for part in parts {
            let fields = part.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first, let url = safeURL(String(first)) else { continue }
            var width: Int?
            if let descriptor = fields.dropFirst().first, descriptor.hasSuffix("w") {
                width = Int(descriptor.dropLast())
            }
            candidates.append((url: url, width: width))
        }
        let sized = candidates.compactMap { c in c.width.map { (url: c.url, width: $0) } }
        guard !sized.isEmpty else { return candidates.last?.url }
        if let fit = sized.filter({ $0.width <= 1600 }).max(by: { $0.width < $1.width }) {
            return fit.url
        }
        return sized.min(by: { $0.width < $1.width })?.url
    }

    /// `<p></p>`, a figure whose video was dropped, and the like. Repeated so
    /// a figure that held only an empty caption goes too.
    private static func removingEmptyElements(_ html: String) -> String {
        var s = html
        for _ in 0..<4 {
            let ns = s as NSString
            let next = emptyElement.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            if next == s { break }
            s = next
        }
        return s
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
