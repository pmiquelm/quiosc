import Foundation
import os

/// Guardian Open Platform, developer key (non-commercial; 1 call/s, 500/day).
/// One search per enabled Guardian section id — never one unfiltered search.
/// Its drafts may insert rows, but only URLs those section calls returned.
struct GuardianAPISource: ArticleSource {
    let apiKey: String
    let sectionIDs: [String]
    let session: URLSession

    var id: String { "guardian.api" }
    var publication: PublicationID { .guardian }
    var mergePolicy: MergePolicy { .api }

    func fetch(since: Date?) async throws -> [ArticleDraft] {
        guard !apiKey.isEmpty else { throw SourceError.notConfigured }
        var all: [ArticleDraft] = []
        var firstError: Error?
        // Serial, about one call per second: these are not part of the RSS burst.
        for (index, section) in sectionIDs.enumerated() {
            if index > 0 { try await Task.sleep(nanoseconds: 1_100_000_000) }
            do {
                let (data, _) = try await QuioscHTTP.get(Self.requestURL(section: section, apiKey: apiKey), session: session)
                all += try Self.parse(data, requestedSection: section)
            } catch {
                Logger.refresh.error("source guardian.api section=\(section, privacy: .public) \(String(describing: type(of: error)), privacy: .public)")
                firstError = firstError ?? error
            }
        }
        if all.isEmpty, let firstError { throw firstError }
        return all
    }

    static func requestURL(section: String, apiKey: String) -> URL {
        var c = URLComponents(string: "https://content.guardianapis.com/search")!
        c.queryItems = [
            URLQueryItem(name: "section", value: section),
            URLQueryItem(name: "order-by", value: "newest"),
            // `body` is the HTML field. `bodyText` (plain text) is never requested.
            URLQueryItem(name: "show-fields", value: "headline,trailText,thumbnail,byline,body,wordcount"),
            URLQueryItem(name: "page-size", value: "50"),
            URLQueryItem(name: "api-key", value: apiKey),
        ]
        return c.url!
    }

    /// Keeps only results whose `sectionId` is the section that was asked for.
    /// `headline`, `trailText`, `byline` are HTML: tag-stripped before the cap.
    static func parse(_ data: Data, requestedSection: String) throws -> [ArticleDraft] {
        let decoded: GuardianSearchResponse
        do {
            decoded = try JSONDecoder().decode(GuardianSearchResponse.self, from: data)
        } catch {
            throw SourceError.badPayload
        }
        return decoded.response.results.compactMap { r in
            guard r.sectionId == requestedSection,
                  let url = URL(string: r.webUrl), url.scheme == "https",
                  let host = url.host, host == "www.theguardian.com" || host.hasSuffix(".theguardian.com") else { return nil }
            let f = r.fields
            let title = HTMLText.plainText(fromHTML: f?.headline ?? "")
            guard !title.isEmpty else { return nil }
            let byline = HTMLText.plainText(fromHTML: f?.byline ?? "")
            let body = f?.body.flatMap(HTMLSanitizer.sanitize)
            let words = f?.wordcount.flatMap { Int($0) } ?? body.map(WordCount.count(html:))
            return ArticleDraft(
                canonicalURL: canonicalArticleURL(url),
                publication: .guardian,
                title: title,
                standfirst: Standfirst.cap(HTMLText.plainText(fromHTML: f?.trailText ?? "")),
                publishedAt: FeedDate.parse(r.webPublicationDate ?? "") ?? Date(),
                section: r.sectionName,
                byline: byline.isEmpty ? nil : byline,
                thumbnailURL: f?.thumbnail.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil },
                guardianBodyHTML: body,
                araBodyHTML: nil,
                feedURL: nil,
                wordCount: words.flatMap { $0 > 0 ? $0 : nil }
            )
        }
    }
}

/// Only the fields we keep. `bodyText` is not declared, so it is never decoded.
struct GuardianSearchResponse: Decodable {
    struct Response: Decodable {
        let status: String?
        let results: [Result]
    }

    struct Result: Decodable {
        let sectionId: String?
        let sectionName: String?
        let webUrl: String
        let webPublicationDate: String?
        let fields: Fields?
    }

    struct Fields: Decodable {
        let headline: String?
        let trailText: String?
        let thumbnail: String?
        let byline: String?
        let body: String?
        /// The API sends it as a string ("1234").
        let wordcount: String?
    }

    let response: Response
}
