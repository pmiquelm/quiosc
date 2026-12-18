import XCTest
@testable import Quiosc

final class PageMetadataTests: XCTestCase {
    private let page = URL(string: "https://www.example.com/2026/12/a-story")!

    func testOpenGraphTagsWinOverTitleAndDescription() {
        let html = """
        <html><head>
        <title>A story | Example</title>
        <meta name="description" content="Plain description">
        <meta content="The &amp; real title" property="og:title" />
        <meta property='og:description' content='What it is about.'>
        <meta property="og:image" content="/img/lead.jpg">
        <meta property="og:site_name" content="Example Weekly">
        <meta name="author" content="Jane Writer">
        </head><body></body></html>
        """
        let m = PageMetadata.parse(html: html, pageURL: page)
        XCTAssertEqual(m.title, "The & real title")
        XCTAssertEqual(m.summary, "What it is about.")
        XCTAssertEqual(m.imageURL?.absoluteString, "https://www.example.com/img/lead.jpg")
        XCTAssertEqual(m.siteName, "Example Weekly")
        XCTAssertEqual(m.author, "Jane Writer")
    }

    func testFallsBackToTitleTagAndMetaDescription() {
        let html = "<head><title>\n  Just a page  \n</title><meta name=\"description\" content=\"Short.\"></head>"
        let m = PageMetadata.parse(html: html, pageURL: page)
        XCTAssertEqual(m.title, "Just a page")
        XCTAssertEqual(m.summary, "Short.")
        XCTAssertNil(m.imageURL)
        XCTAssertNil(m.siteName)
    }

    func testAuthorLinksAreNotNames() {
        let html = "<meta property=\"article:author\" content=\"https://www.facebook.com/someone\">"
        XCTAssertNil(PageMetadata.parse(html: html, pageURL: page).author)
    }

    func testSiteLabelDropsWww() {
        XCTAssertEqual(PageMetadata.siteLabel(for: page), "example.com")
        XCTAssertEqual(PageMetadata.siteLabel(for: URL(string: "https://blog.example.org/x")!), "blog.example.org")
    }
}

final class SharedPageTests: XCTestCase {
    func testInboxKeepsOrderDropsRepeatsAndEmpties() throws {
        let suite = "quiosc.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        ShareInbox.add(.init(url: "https://a.com/1", title: "One", sharedAt: t0), defaults: defaults)
        ShareInbox.add(.init(url: "https://b.com/2", title: nil, sharedAt: t0), defaults: defaults)
        ShareInbox.add(.init(url: "https://a.com/1", title: "One again", sharedAt: t0), defaults: defaults)
        let items = ShareInbox.takeAll(defaults: defaults)
        XCTAssertEqual(items.map(\.url), ["https://b.com/2", "https://a.com/1"])
        XCTAssertEqual(items.last?.title, "One again")
        XCTAssertTrue(ShareInbox.takeAll(defaults: defaults).isEmpty)
    }

    @MainActor
    func testDraftIsDatedWhenSharedAndUsesTheHint() {
        let url = URL(string: "https://www.example.com/a")!
        let shared = Date(timeIntervalSince1970: 1_800_000_000)
        let d = AdHocImport.draft(for: url, item: .init(url: url.absoluteString, title: "  A  page ", sharedAt: shared))
        XCTAssertEqual(d.publication, .adHoc)
        XCTAssertEqual(d.title, "A page")
        XCTAssertEqual(d.publishedAt, shared)
        XCTAssertEqual(d.section, "example.com")

        let bare = AdHocImport.draft(for: url, item: .init(url: url.absoluteString, title: nil, sharedAt: shared))
        XCTAssertEqual(bare.title, "example.com")
    }

    @MainActor
    func testPageFetchedAtShareTimeFillsTheStory() throws {
        let url = URL(string: "https://www.example.com/a")!
        let item = ShareInbox.Item(
            url: url.absoluteString, title: "Hint", sharedAt: Date(),
            page: .init(title: "Real title", summary: "About it.", imageURL: "https://example.com/i.jpg", siteName: "Example", author: nil)
        )
        let article = Article(draft: AdHocImport.draft(for: url, item: item), sourceID: AdHocImport.sourceID, fetchedAt: Date())
        AdHocImport.apply(PageMetadata(try XCTUnwrap(item.page)), to: article)
        XCTAssertEqual(article.title, "Real title")
        XCTAssertEqual(article.standfirst, "About it.")
        XCTAssertEqual(article.thumbnailURL, "https://example.com/i.jpg")
        XCTAssertEqual(article.section, "Example")
    }
}
