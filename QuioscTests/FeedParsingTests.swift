import XCTest
@testable import Quiosc

final class RSSParsingTests: XCTestCase {
    func testGuardianRSS() throws {
        let drafts = try Fixture.rss("guardian_rss", publication: .guardian, chip: "World")
        let d = try XCTUnwrap(drafts.first)
        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(d.canonicalURL.absoluteString, "https://www.theguardian.com/world/2026/nov/02/synthetic-harbour")
        XCTAssertEqual(d.standfirst, "A short synthetic standfirst written for tests.")
        XCTAssertEqual(d.thumbnailURL?.absoluteString, "https://i.guim.co.uk/img/large.jpg", "widest media:content")
        XCTAssertEqual(d.byline, "Test Writer")
        XCTAssertEqual(d.section, "World")
        XCTAssertNil(d.guardianBodyHTML, "Guardian RSS never fills the API body column")
        XCTAssertNil(d.araBodyHTML)
    }

    func testNYTRSS() throws {
        let d = try XCTUnwrap(Fixture.rss("nyt_rss", publication: .nyt).first)
        XCTAssertEqual(d.title, "Synthetic Times Headline")
        XCTAssertEqual(d.standfirst, "A plain one-line summary used only for tests.")
        XCTAssertEqual(d.thumbnailURL?.absoluteString, "https://static01.nyt.com/images/synthetic.jpg")
        XCTAssertNil(d.guardianBodyHTML)
        XCTAssertNil(d.araBodyHTML)
    }

    func testNewYorkerHideList() throws {
        let drafts = try Fixture.rss("newyorker_rss", publication: .newYorker)
        XCTAssertEqual(drafts.count, 3)
        let podcast = try XCTUnwrap(drafts.first { $0.title.contains("Radio Hour") })
        let fiction = try XCTUnwrap(drafts.first { $0.title.contains("Short Story") })
        let gifts = try XCTUnwrap(drafts.first { $0.title.contains("Gift Guide") })
        XCTAssertTrue(podcast.isHiddenByDefault)
        XCTAssertFalse(fiction.isHiddenByDefault, "Magazine / Fiction must stay")
        XCTAssertTrue(gifts.isHiddenByDefault, "Gift Guide matches on the title")
        XCTAssertEqual(fiction.section, "Fiction")
        XCTAssertEqual(fiction.canonicalURL.absoluteString, "https://www.newyorker.com/magazine/2026/11/09/a-synthetic-short-story", "link, not the opaque guid")
    }

    func testNewYorkerFilterCategories() {
        for c in ["Cartoons / Daily Cartoon", "Humor / Shouts & Murmurs", "Culture / The New Yorker Festival", "Culture / Video Dept.", "Culture / Goings On", "Culture / Gift Guides"] {
            XCTAssertTrue(NewYorkerFilter.isHidden(title: "x", categories: [c]), c)
        }
        for c in ["Magazine / Poems", "Magazine / Profiles", "News / The Lede", "Culture / Critic’s Notebook"] {
            XCTAssertFalse(NewYorkerFilter.isHidden(title: "x", categories: [c]), c)
        }
    }

    func testConstructionPhysicsRSS() throws {
        let d = try XCTUnwrap(Fixture.rss("constructionphysics_rss", publication: .constructionPhysics).first)
        XCTAssertEqual(d.title, "A Synthetic Essay")
        XCTAssertEqual(d.standfirst, "One synthetic sentence about buildings.")
        XCTAssertEqual(d.byline, "Test Writer")
        XCTAssertNil(d.section)
        XCTAssertEqual(d.canonicalURL.absoluteString, "https://www.construction-physics.com/p/a-synthetic-essay")
        XCTAssertEqual(d.thumbnailURL?.absoluteString, "https://substackcdn.com/image/synthetic.png", "image enclosure")
        XCTAssertNil(d.araBodyHTML, "content:encoded is never stored")
    }

    func testClaudeDevRSS() throws {
        let d = try XCTUnwrap(Fixture.rss("claudedev_rss", publication: .claudeDev).first)
        XCTAssertEqual(d.title, "A Synthetic Post")
        XCTAssertEqual(d.standfirst, "One synthetic sentence about agents.")
        XCTAssertEqual(d.byline, "Test Writer")
        XCTAssertEqual(d.section, "Playbooks", "the item's category")
        XCTAssertEqual(d.canonicalURL.absoluteString, "https://claude.dev/blog/a-synthetic-post", "trailing slash dropped; the site redirects to it")
        XCTAssertNil(d.thumbnailURL)
        XCTAssertNil(d.araBodyHTML)
    }

    func testEconomistRSS() throws {
        let d = try XCTUnwrap(Fixture.rss("economist_rss", publication: .economist, chip: "Leaders").first)
        XCTAssertEqual(d.title, "A synthetic leader")
        XCTAssertEqual(d.standfirst, "One synthetic sentence of standfirst")
        XCTAssertEqual(d.canonicalURL.absoluteString, "https://www.economist.com/leaders/2026/10/29/a-synthetic-leader", "link, not the UUID guid")
        XCTAssertNil(d.thumbnailURL)
    }

    func testAraRSSStoresSanitizedBody() throws {
        let drafts = try Fixture.rss("ara_rss", publication: .ara)
        XCTAssertEqual(drafts.count, 2)

        let first = drafts[0]
        XCTAssertEqual(first.standfirst, "Subtítol sintètic de prova")
        XCTAssertEqual(first.byline, "Redacció")
        let body = try XCTUnwrap(first.araBodyHTML)
        XCTAssertTrue(body.contains("<p>Primer paràgraf sintètic."))
        XCTAssertTrue(body.contains(#"<img src="https://static1.ara.cat/clip/sintetic.jpg" alt="Foto sintètica">"#))
        XCTAssertTrue(body.contains(#"<a href="https://www.ara.cat/altres">"#))
        for forbidden in ["script", "iframe", "onerror", "http://insecure"] {
            XCTAssertFalse(body.contains(forbidden), forbidden)
        }
        XCTAssertEqual(first.thumbnailURL?.absoluteString, "https://static1.ara.cat/clip/sintetic.jpg")
        XCTAssertNil(first.guardianBodyHTML)

        // Empty <subtitle>: the standfirst is the first sentence of the description.
        XCTAssertEqual(drafts[1].standfirst, "Només una frase de prova.")
    }
}

final class APIParsingTests: XCTestCase {
    func testGuardianAPIKeepsOnlyRequestedSectionAndHTMLBody() throws {
        let drafts = try GuardianAPISource.parse(Fixture.data("guardian_api", "json"), requestedSection: "world")
        XCTAssertEqual(drafts.count, 2, "the sport result is not inserted")
        XCTAssertFalse(drafts.contains { $0.canonicalURL.path.hasPrefix("/sport") })

        let first = drafts[0]
        XCTAssertEqual(first.title, "Synthetic headline about a harbour")
        XCTAssertEqual(first.standfirst, "A synthetic trail & text.")
        XCTAssertEqual(first.byline, "Test Writer")
        let body = try XCTUnwrap(first.guardianBodyHTML)
        XCTAssertTrue(body.hasPrefix("<p>First synthetic paragraph.</p>"))
        XCTAssertFalse(body.contains("onclick"))
        XCTAssertFalse(body.contains("bad()"))
        XCTAssertFalse(body.contains("PLAIN TEXT"))

        // bodyText alone is ignored: no body column, so the row falls through to the web view.
        XCTAssertNil(drafts[1].guardianBodyHTML)
    }

    func testGuardianRequestIsSectionScoped() {
        let url = GuardianAPISource.requestURL(section: "uk-news", apiKey: "k")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "section" }?.value, "uk-news")
        let fields = items.first { $0.name == "show-fields" }?.value ?? ""
        XCTAssertTrue(fields.contains("body"))
        XCTAssertFalse(fields.contains("bodyText"))
    }

    func testNYTTopStories() throws {
        let drafts = try NYTTopStoriesSource.parse(Fixture.data("nyt_topstories", "json"))
        XCTAssertEqual(drafts.count, 1, "the item with an empty URL is skipped")
        let d = drafts[0]
        XCTAssertEqual(d.standfirst, "A synthetic abstract, a sentence long.")
        XCTAssertEqual(d.thumbnailURL?.absoluteString, "https://static01.nyt.com/images/large.jpg")
        XCTAssertEqual(d.section, "U.S.")
        XCTAssertNil(d.guardianBodyHTML)
    }

    func testAdaptersRefuseEmptyKey() async {
        let session = URLSession(configuration: .ephemeral)
        do {
            _ = try await GuardianAPISource(apiKey: "", sectionIDs: ["world"], session: session).fetch(since: nil)
            XCTFail("expected notConfigured")
        } catch {
            XCTAssertEqual(error as? SourceError, .notConfigured)
        }
        do {
            _ = try await NYTTopStoriesSource(apiKey: "", session: session).fetch(since: nil)
            XCTFail("expected notConfigured")
        } catch {
            XCTAssertEqual(error as? SourceError, .notConfigured)
        }
    }
}

final class FeedCatalogTests: XCTestCase {
    func testCatalogCoversFivePapersAndSkipsRejectedFeeds() {
        let urls = FeedCatalog.defaults.map(\.url)
        XCTAssertEqual(Set(FeedCatalog.defaults.map(\.publication)), Set(PublicationID.papersOrder))
        XCTAssertFalse(urls.contains { $0.contains("the-world-this-week") })
        XCTAssertFalse(urls.contains("https://www.economist.com/latest/rss.xml"))
        XCTAssertFalse(urls.contains { $0.contains("1059148") }, "numeric Ara climate feed")
        XCTAssertEqual(Set(urls).count, urls.count, "no duplicates")
    }
}
