import Foundation

/// Title, summary, picture and site name from a web page's `<head>`: the
/// Open Graph / Twitter tags most sites carry, else `<title>` and the meta
/// description. Used for pages shared to Quiosc ("Ad hoc" stories).
struct PageMetadata: Equatable, Sendable {
    var title: String?
    var summary: String?
    var imageURL: URL?
    var siteName: String?
    var author: String?

    /// Only the head matters, and some pages are megabytes of inline script.
    static let scanLimit = 400_000

    private static let metaTag = try! NSRegularExpression(pattern: "<meta\\b[^>]*>", options: [.caseInsensitive])
    private static let titleTag = try! NSRegularExpression(pattern: "<title\\b[^>]*>(.*?)</title>", options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let attribute = try! NSRegularExpression(
        pattern: "([a-zA-Z:_-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
    )

    static func parse(html fullHTML: String, pageURL: URL) -> PageMetadata {
        let html = String(fullHTML.prefix(scanLimit))
        let ns = html as NSString
        var tags: [String: String] = [:]
        for match in metaTag.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            var attrs: [String: String] = [:]
            let tns = tag as NSString
            for a in attribute.matches(in: tag, range: NSRange(location: 0, length: tns.length)) {
                let name = tns.substring(with: a.range(at: 1)).lowercased()
                let value = (2...4).lazy
                    .map { a.range(at: $0) }
                    .first { $0.location != NSNotFound }
                    .map { tns.substring(with: $0) } ?? ""
                attrs[name] = value
            }
            guard let key = (attrs["property"] ?? attrs["name"] ?? attrs["itemprop"])?.lowercased(),
                  let content = attrs["content"] else { continue }
            let text = HTMLText.plainText(fromHTML: content)
            // The first of each wins: pages sometimes repeat a tag lower down.
            if !text.isEmpty, tags[key] == nil { tags[key] = text }
        }

        var titleText: String?
        if let m = titleTag.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
            let t = HTMLText.plainText(fromHTML: ns.substring(with: m.range(at: 1)))
            if !t.isEmpty { titleText = t }
        }

        func first(_ keys: String...) -> String? { keys.lazy.compactMap { tags[$0] }.first }

        let image = first("og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src")
            .flatMap { URL(string: $0, relativeTo: pageURL)?.absoluteURL }
            .flatMap { $0.scheme == "https" || $0.scheme == "http" ? $0 : nil }
        let author = first("author", "article:author", "parsely-author", "sailthru.author")
            // Facebook profile links are not names.
            .flatMap { $0.hasPrefix("http") ? nil : $0 }

        return PageMetadata(
            title: first("og:title", "twitter:title") ?? titleText,
            summary: first("og:description", "twitter:description", "description"),
            imageURL: image,
            siteName: first("og:site_name", "application-name"),
            author: author
        )
    }

    /// "nytimes.com" from "https://www.nytimes.com/…": the label on a row
    /// until the page's own site name is known.
    static func siteLabel(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Text of a page, whatever its encoding claims.
    static func decode(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }
}
