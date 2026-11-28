import XCTest
@testable import Quiosc

final class ReadingPlaceTests: XCTestCase {
    func testFractionAtTopMiddleAndBottom() {
        XCTAssertEqual(ReadingPlace.fraction(offsetY: 0, contentHeight: 3000, viewportHeight: 1000), 0)
        XCTAssertEqual(ReadingPlace.fraction(offsetY: 1000, contentHeight: 3000, viewportHeight: 1000), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ReadingPlace.fraction(offsetY: 2000, contentHeight: 3000, viewportHeight: 1000), 1)
    }

    func testFractionIsClampedAndShortPagesAreAtTop() {
        XCTAssertEqual(ReadingPlace.fraction(offsetY: -80, contentHeight: 3000, viewportHeight: 1000), 0)
        XCTAssertEqual(ReadingPlace.fraction(offsetY: 2500, contentHeight: 3000, viewportHeight: 1000), 1)
        XCTAssertEqual(ReadingPlace.fraction(offsetY: 10, contentHeight: 800, viewportHeight: 1000), 0)
    }

    func testOffsetRoundTripsOnAPageThatGrew() {
        let saved = ReadingPlace.fraction(offsetY: 1500, contentHeight: 4000, viewportHeight: 1000)
        // Same page, laid out taller the next time: lands at the same fraction.
        let y = ReadingPlace.offsetY(for: saved, contentHeight: 7000, viewportHeight: 1000)
        XCTAssertEqual(y, 3000, accuracy: 0.001)
    }

    func testScrollScriptNeverIndexesBelowZero() {
        XCTAssertTrue(ReadingPlace.scrollToParagraphScript(-3).contains("[0]"))
        XCTAssertTrue(ReadingPlace.scrollToParagraphScript(12).contains("[12]"))
    }
}

final class ContentBlockerTests: XCTestCase {
    private func blocked(_ url: String) -> Bool {
        ContentBlocker.adHosts.contains { host in
            let regex = try! NSRegularExpression(pattern: ContentBlocker.urlFilter(forHost: host), options: .caseInsensitive)
            return regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
        }
    }

    func testRulesAreValidJSON() throws {
        let data = Data(ContentBlocker.rulesJSON.utf8)
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(rules.count, ContentBlocker.adHosts.count + 1)
    }

    func testBlocksAdNetworksAndTheirSubdomains() {
        XCTAssertTrue(blocked("https://securepubads.g.doubleclick.net/tag/js/gpt.js"))
        XCTAssertTrue(blocked("https://pagead2.googlesyndication.com/pagead/show_ads.js"))
        XCTAssertTrue(blocked("https://cdn.taboola.com/libtrc/x/loader.js"))
        XCTAssertTrue(blocked("https://c.amazon-adsystem.com/aax2/apstag.js"))
    }

    func testLeavesPublishersLoginAndPaywallAlone() {
        XCTAssertFalse(blocked("https://www.nytimes.com/2026/11/28/world/story.html"))
        XCTAssertFalse(blocked("https://myaccount.nytimes.com/auth/login"))
        XCTAssertFalse(blocked("https://www.economist.com/leaders/2026/11/28/x"))
        XCTAssertFalse(blocked("https://experience.tinypass.com/xbuilder/experience/load"))
        XCTAssertFalse(blocked("https://www.ara.cat/media/x.html"))
        // A look-alike host is not the ad network.
        XCTAssertFalse(blocked("https://notdoubleclick.net.example.com/"))
    }
}

final class ReaderExtractorTests: XCTestCase {
    private let longParagraphs = String(repeating: "<p>This is a long sentence of the article body that keeps going. </p>", count: 20)

    func testAcceptsAFullArticleAndSanitizesIt() throws {
        let page = try XCTUnwrap(ReaderExtractor.page(from: [
            "title": "A headline",
            "byline": "By <b>Someone</b>",
            "siteName": "",
            "lang": "en-GB",
            "content": "<div><script>alert(1)</script>" + longParagraphs + "<iframe src=\"https://x\"></iframe></div>",
        ]))
        XCTAssertEqual(page.title, "A headline")
        XCTAssertEqual(page.byline, "By Someone")
        XCTAssertNil(page.siteName)
        XCTAssertEqual(page.lang, "en-GB")
        XCTAssertFalse(page.bodyHTML.contains("script"))
        XCTAssertFalse(page.bodyHTML.contains("iframe"))
        XCTAssertTrue(page.bodyHTML.contains("<p>"))
    }

    func testLanguageTagMustLookLikeOne() {
        XCTAssertEqual(ReaderExtractor.languageTag("ca"), "ca")
        XCTAssertNil(ReaderExtractor.languageTag("x"))
        XCTAssertNil(ReaderExtractor.languageTag(#"en" onload="x"#))
        XCTAssertNil(ReaderExtractor.languageTag(nil))
    }

    func testRejectsATeaserAndNonResults() {
        XCTAssertNil(ReaderExtractor.page(from: ["title": "T", "content": "<p>Subscribe to keep reading.</p>"]))
        XCTAssertNil(ReaderExtractor.page(from: nil))
        XCTAssertNil(ReaderExtractor.page(from: NSNull()))
    }
}
