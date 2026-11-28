import Foundation
import os

struct RSSArticleSource: ArticleSource {
    /// The feed URL string; also the `FeedSource.url` row it reports to.
    let id: String
    let publication: PublicationID
    let feedURL: URL
    let chip: String?
    let session: URLSession

    func fetch(since: Date?) async throws -> [ArticleDraft] {
        let start = Date()
        let (data, status) = try await QuioscHTTP.get(feedURL, session: session)
        let items = try RSSParser.parse(data)
        let drafts = RSSMapper.drafts(from: items, publication: publication, feedURL: feedURL, chip: chip)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        Logger.refresh.info("source \(id, privacy: .public) status=\(status) items=\(drafts.count) \(ms)ms")
        return drafts
    }
}
