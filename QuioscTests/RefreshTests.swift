import SwiftData
import XCTest
@testable import Quiosc

@MainActor
final class RefreshTests: XCTestCase {
    private var container: ModelContainer!
    private var coordinator: RefreshCoordinator!

    override func setUp() async throws {
        container = try QuioscStore.makeContainer(inMemory: true)
        coordinator = RefreshCoordinator(container: container, session: URLSession(configuration: .ephemeral))
    }

    private func articles() throws -> [Article] {
        try container.mainContext.fetch(FetchDescriptor<Article>())
    }

    private func addFeed(_ url: String) {
        container.mainContext.insert(FeedSource(url: url, publicationRaw: "guardian", sectionName: "x", chip: nil, enabled: true, sortOrder: 0))
        try? container.mainContext.save()
    }

    func testSecondRefreshDoesNotDuplicate() async throws {
        let source = StubSource(id: "feed-a", publication: .guardian, drafts: [
            makeDraft("https://www.theguardian.com/a"),
            makeDraft("https://www.theguardian.com/b"),
        ])
        await coordinator.refresh(using: [source])
        await coordinator.refresh(using: [source])
        XCTAssertEqual(try articles().count, 2)
    }

    func testFailedSourceKeepsItsRowsAndDoesNotBlockOthers() async throws {
        addFeed("feed-good")
        addFeed("feed-bad")
        let badFirst = StubSource(id: "feed-bad", publication: .guardian, drafts: [makeDraft("https://www.theguardian.com/old")])
        await coordinator.refresh(using: [badFirst])

        let good = StubSource(id: "feed-good", publication: .guardian, drafts: [makeDraft("https://www.theguardian.com/new")])
        let bad = StubSource(id: "feed-bad", publication: .guardian, error: .http(503))
        await coordinator.refresh(using: [good, bad])

        let urls = Set(try articles().map(\.canonicalURL))
        XCTAssertEqual(urls, ["https://www.theguardian.com/old", "https://www.theguardian.com/new"])

        let feeds = try container.mainContext.fetch(FetchDescriptor<FeedSource>())
        XCTAssertEqual(feeds.first { $0.url == "feed-bad" }?.lastError, "HTTP 503")
        XCTAssertNil(feeds.first { $0.url == "feed-good" }?.lastError)
        XCTAssertNotNil(feeds.first { $0.url == "feed-good" }?.lastSuccessAt)
    }

    func testRSSPassDoesNotBlankGuardianBody() async throws {
        let url = "https://www.theguardian.com/world/x"
        let api = StubSource(id: "guardian.api", publication: .guardian, mergePolicy: .api, drafts: [
            makeDraft(url, title: "API title", standfirst: "API standfirst", guardianBody: "<p>Body</p>"),
        ])
        await coordinator.refresh(using: [api])

        let rss = StubSource(id: "feed-rss", publication: .guardian, drafts: [
            makeDraft(url, title: "RSS title", standfirst: "RSS standfirst", guardianBody: nil),
        ])
        await coordinator.refresh(using: [rss])

        let a = try XCTUnwrap(try articles().first)
        XCTAssertEqual(a.guardianBodyHTML, "<p>Body</p>")
        XCTAssertEqual(a.title, "API title", "RSS does not overwrite API fields")
        XCTAssertEqual(a.standfirst, "API standfirst")
    }

    func testOldDraftsPastTheNewestTenAreNotInserted() async throws {
        let old = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        let recent = (0..<RefreshCoordinator.keepNewestPerPaper).map {
            makeDraft("https://www.economist.com/new-\($0)", publication: .economist)
        }
        let source = StubSource(id: "feed-a", publication: .economist, drafts: recent + [
            makeDraft("https://www.economist.com/old", publication: .economist, publishedAt: old),
        ])
        await coordinator.refresh(using: [source])
        let urls = Set(try articles().map(\.canonicalURL))
        XCTAssertEqual(urls.count, RefreshCoordinator.keepNewestPerPaper)
        XCTAssertFalse(urls.contains("https://www.economist.com/old"))
    }

    func testPruneKeepsSavedRows() throws {
        let context = container.mainContext
        let old = Calendar.current.date(byAdding: .day, value: -20, to: Date())!
        let unsaved = Article(draft: makeDraft("https://x.com/1", publishedAt: old), sourceID: "s", fetchedAt: old)
        let saved = Article(draft: makeDraft("https://x.com/2", publishedAt: old), sourceID: "s", fetchedAt: old)
        saved.isSaved = true
        context.insert(unsaved)
        context.insert(saved)
        try fillPaperWithRecentStories()

        coordinator.prune()
        XCTAssertEqual(Set(try articles().map(\.canonicalURL)).intersection(["https://x.com/1", "https://x.com/2"]), ["https://x.com/2"])
    }

    /// The paper's newest `keepNewestPerPaper`, all recent, so older rows are
    /// past both the window and the keep-10 rule.
    private func fillPaperWithRecentStories(_ publication: PublicationID = .guardian) throws {
        for i in 0..<RefreshCoordinator.keepNewestPerPaper {
            let d = makeDraft("https://x.com/recent-\(publication.rawValue)-\(i)", publication: publication)
            container.mainContext.insert(Article(draft: d, sourceID: "s", fetchedAt: Date()))
        }
        try container.mainContext.save()
    }

    func testPruneKeepsEachPapersNewestTenWhateverTheirAge() throws {
        let context = container.mainContext
        // A weekly paper: 12 posts, a week apart, all but two past 14 days.
        for week in 0..<12 {
            let date = Calendar.current.date(byAdding: .day, value: -7 * week, to: Date())!
            let d = makeDraft("https://claude.dev/blog/\(week)/", publication: .claudeDev, publishedAt: date)
            context.insert(Article(draft: d, sourceID: "s", fetchedAt: date))
        }
        try context.save()

        coordinator.prune()
        let kept = Set(try articles().map(\.canonicalURL))
        XCTAssertEqual(kept, Set((0..<10).map { "https://claude.dev/blog/\($0)/" }))
    }

    func testRefreshInsertsAFeedsNewestTenEvenWhenOld() async throws {
        let old = Calendar.current.date(byAdding: .day, value: -60, to: Date())!
        let drafts = (0..<12).map { i in
            makeDraft("https://www.construction-physics.com/p/\(i)", publication: .constructionPhysics,
                      publishedAt: old.addingTimeInterval(-Double(i) * 86_400))
        }
        await coordinator.refresh(using: [StubSource(id: "cp", publication: .constructionPhysics, drafts: drafts)])
        let kept = Set(try articles().map(\.canonicalURL))
        XCTAssertEqual(kept, Set((0..<10).map { "https://www.construction-physics.com/p/\($0)" }))
    }

    func testPruneDeletesArchiveFilesWithTheirRows() throws {
        let context = container.mainContext
        let old = Calendar.current.date(byAdding: .day, value: -20, to: Date())!
        let unsaved = Article(draft: makeDraft("https://x.com/archived", publishedAt: old), sourceID: "s", fetchedAt: old)
        let saved = Article(draft: makeDraft("https://x.com/archived-saved", publishedAt: old), sourceID: "s", fetchedAt: old)
        saved.isSaved = true
        context.insert(unsaved)
        context.insert(saved)
        try ArticleArchive.write(Data("a".utf8), for: unsaved)
        try ArticleArchive.write(Data("b".utf8), for: saved)
        try fillPaperWithRecentStories()
        let doomedFile = try XCTUnwrap(ArticleArchive.existingFile(for: unsaved))
        let keptFile = try XCTUnwrap(ArticleArchive.existingFile(for: saved))
        defer { try? FileManager.default.removeItem(at: keptFile) }

        coordinator.prune()
        XCTAssertFalse(FileManager.default.fileExists(atPath: doomedFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptFile.path))
    }

    func testArchivePathIsStablePerURL() {
        let a = ArticleArchive.relativePath(for: "https://www.nytimes.com/2026/11/28/world/x.html")
        XCTAssertEqual(a, ArticleArchive.relativePath(for: "https://www.nytimes.com/2026/11/28/world/x.html"))
        XCTAssertNotEqual(a, ArticleArchive.relativePath(for: "https://www.nytimes.com/2026/11/28/world/y.html"))
        XCTAssertTrue(a.hasPrefix("archives/") && a.hasSuffix(".webarchive"))
    }

    func testSiteKeyIgnoresWWW() {
        XCTAssertEqual(PrefetchSettings.siteKey(URL(string: "https://www.NYTimes.com/2026/x.html")!), "nytimes.com")
        XCTAssertEqual(PrefetchSettings.siteKey(URL(string: "https://nytimes.com/y")!), "nytimes.com")
        XCTAssertEqual(PrefetchSettings.siteKey(URL(string: "https://www.economist.com/z")!), "economist.com")
    }

    func testAraExcerptOpensTheWebPageAndFullTextStaysNative() {
        let excerpt = Article(
            draft: makeDraft("https://www.ara.cat/a", publication: .ara, araBody: "<p>Només el primer paràgraf.</p>"),
            sourceID: "s", fetchedAt: Date()
        )
        XCTAssertNil(excerpt.nativeBodyHTML)

        let paragraph = "<p>" + String(repeating: "Text sencer de l'article. ", count: 80) + "</p>"
        let full = Article(
            draft: makeDraft("https://www.ara.cat/b", publication: .ara, araBody: paragraph),
            sourceID: "s", fetchedAt: Date()
        )
        XCTAssertEqual(full.nativeBodyHTML, paragraph)
    }

    func testGuardianSectionIDsSkipInternational() throws {
        try FeedCatalog.seed(into: container.mainContext)
        let feeds = try container.mainContext.fetch(FetchDescriptor<FeedSource>())
        XCTAssertEqual(Set(FeedCatalog.guardianSectionIDs(from: feeds)), ["world", "uk-news", "us-news", "commentisfree"])
    }
}
