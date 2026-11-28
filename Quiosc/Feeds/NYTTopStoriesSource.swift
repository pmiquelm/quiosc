import Foundation

/// NYT Top Stories `home.json`: one call per refresh, only with a key.
/// Metadata only (abstract, url, multimedia). There is no body field.
struct NYTTopStoriesSource: ArticleSource {
    let apiKey: String
    let session: URLSession

    var id: String { "nyt.topstories.home" }
    var publication: PublicationID { .nyt }
    var mergePolicy: MergePolicy { .api }

    func fetch(since: Date?) async throws -> [ArticleDraft] {
        guard !apiKey.isEmpty else { throw SourceError.notConfigured }
        var c = URLComponents(string: "https://api.nytimes.com/svc/topstories/v2/home.json")!
        c.queryItems = [URLQueryItem(name: "api-key", value: apiKey)]
        let (data, _) = try await QuioscHTTP.get(c.url!, session: session)
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> [ArticleDraft] {
        let decoded: NYTTopStoriesResponse
        do {
            decoded = try JSONDecoder().decode(NYTTopStoriesResponse.self, from: data)
        } catch {
            throw SourceError.badPayload
        }
        return decoded.results.compactMap { s in
            guard let raw = s.url, let url = URL(string: raw), url.scheme == "https",
                  url.host?.hasSuffix("nytimes.com") == true else { return nil }
            let title = HTMLText.plainText(fromHTML: s.title ?? "")
            guard !title.isEmpty else { return nil }
            let image = (s.multimedia ?? [])
                .sorted { ($0.width ?? 0) > ($1.width ?? 0) }
                .compactMap { $0.url.flatMap(URL.init(string:)) }
                .first { $0.scheme == "https" }
            let byline = HTMLText.plainText(fromHTML: s.byline ?? "")
            return ArticleDraft(
                canonicalURL: canonicalArticleURL(url),
                publication: .nyt,
                title: title,
                standfirst: Standfirst.cap(HTMLText.plainText(fromHTML: s.abstract ?? "")),
                publishedAt: FeedDate.parse(s.publishedDate ?? "") ?? Date(),
                section: sectionChip(s.section),
                byline: byline.isEmpty ? nil : byline,
                thumbnailURL: image,
                guardianBodyHTML: nil,
                araBodyHTML: nil,
                feedURL: nil
            )
        }
    }

    private static func sectionChip(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw != "home" else { return nil }
        return raw == "us" ? "U.S." : raw.capitalized
    }
}

struct NYTTopStoriesResponse: Decodable {
    struct Story: Decodable {
        let section: String?
        let title: String?
        let abstract: String?
        let url: String?
        let byline: String?
        let publishedDate: String?
        let multimedia: [Media]?

        enum CodingKeys: String, CodingKey {
            case section, title, abstract, url, byline, multimedia
            case publishedDate = "published_date"
        }
    }

    struct Media: Decodable {
        let url: String?
        let width: Int?
    }

    let results: [Story]
}
