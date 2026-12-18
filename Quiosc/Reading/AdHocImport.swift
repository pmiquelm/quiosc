import Foundation
import SwiftData

/// Pages shared to Quiosc from other apps (the "Quiosc" share extension).
///
/// Each link waiting in `ShareInbox` becomes a saved story under the "Ad hoc"
/// paper, dated when it was shared so it shows at the top of Saved. A link
/// that is already a story (an Economist page that is also in a feed) is just
/// saved. The page is then fetched once for its title, summary and picture.
@MainActor
enum AdHocImport {
    static let sourceID = "adhoc"
    private static var running = false

    static func run(context: ModelContext, session: URLSession = QuioscHTTP.makeSession()) async {
        guard !running else { return }
        running = true
        defer { running = false }

        let items = ShareInbox.takeAll()
        guard !items.isEmpty else { return }

        var added: [Article] = []
        for item in items {
            guard let raw = URL(string: item.url) else { continue }
            let url = canonicalArticleURL(raw)
            let key = url.absoluteString
            let existing = try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.canonicalURL == key })).first
            if let existing {
                existing.isSaved = true
                Diagnostics.shared.log(.app, "shared page already a story, saved: \(url.host ?? "")\(url.path)")
                continue
            }
            let article = Article(draft: draft(for: url, item: item), sourceID: sourceID, fetchedAt: Date())
            article.isSaved = true
            context.insert(article)
            added.append(article)
            Diagnostics.shared.log(.app, "shared page added: \(url.host ?? "")\(url.path)")
        }
        try? context.save()
        ArchivePrefetcher.saveSoon()

        for article in added {
            await fillIn(article, session: session)
        }
        if !added.isEmpty { try? context.save() }
    }

    static func draft(for url: URL, item: ShareInbox.Item) -> ArticleDraft {
        let hint = item.title.map(HTMLText.collapseWhitespace) ?? ""
        return ArticleDraft(
            canonicalURL: url,
            publication: .adHoc,
            title: hint.isEmpty ? PageMetadata.siteLabel(for: url) : Standfirst.cap(hint, max: 200),
            standfirst: "",
            publishedAt: item.sharedAt,
            section: PageMetadata.siteLabel(for: url)
        )
    }

    /// The page's own title, summary, picture, site name and author. Left as
    /// shared if the page cannot be fetched (offline, or the site refuses).
    private static func fillIn(_ article: Article, session: URLSession) async {
        guard let url = article.url,
              let fetched = try? await QuioscHTTP.get(url, session: session) else {
            Diagnostics.shared.log(.app, "shared page: could not fetch its title")
            return
        }
        apply(PageMetadata.parse(html: PageMetadata.decode(fetched.0), pageURL: url), to: article)
    }

    static func apply(_ meta: PageMetadata, to article: Article) {
        if let t = meta.title, !t.isEmpty { article.title = Standfirst.cap(t, max: 200) }
        if let s = meta.summary, !s.isEmpty { article.standfirst = Standfirst.cap(s) }
        if let i = meta.imageURL { article.thumbnailURL = i.absoluteString }
        if let n = meta.siteName, !n.isEmpty { article.section = n }
        if let a = meta.author, !a.isEmpty { article.byline = a }
    }
}
