import WebKit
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

/// A copy already on the phone, opened off screen only to count its words.
@MainActor
final class SavedCopyWordCountTests: XCTestCase {
    private final class Waiter: NSObject, WKNavigationDelegate {
        var finished: XCTestExpectation?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished?.fulfill() }
    }

    func testTextOnlyRulesCompile() async {
        let rules = await ContentBlocker.textOnlyRuleList()
        XCTAssertNotNil(rules)
    }

    func testCountsWordsOfAnArchiveWithTextOnlyRules() async throws {
        let sentence = "The quick brown fox jumps over the lazy dog, and then it rests. "
        let paragraph = "<p>" + String(repeating: sentence, count: 10) + "</p>"
        let html = "<html><head><title>A headline</title></head><body><article><h1>A headline</h1>"
            + String(repeating: paragraph, count: 6) + "</article></body></html>"
        let base = try XCTUnwrap(URL(string: "https://example.com/story"))
        let waiter = Waiter()

        let source = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        source.navigationDelegate = waiter
        let made = expectation(description: "page loaded")
        waiter.finished = made
        source.loadHTMLString(html, baseURL: base)
        await fulfillment(of: [made], timeout: 30)
        let archive: Data? = await withCheckedContinuation { continuation in
            source.createWebArchiveData { continuation.resume(returning: try? $0.get()) }
        }
        let data = try XCTUnwrap(archive)

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let compiled = await ContentBlocker.textOnlyRuleList()
        config.userContentController.add(try XCTUnwrap(compiled))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = waiter
        let opened = expectation(description: "archive loaded")
        waiter.finished = opened
        view.load(data, mimeType: ArticleArchive.mimeType, characterEncodingName: "utf-8", baseURL: base)
        await fulfillment(of: [opened], timeout: 30)

        let extracted = await ReaderExtractor.extract(from: view)
        let page = try XCTUnwrap(extracted)
        // 13 words a sentence, 10 sentences, 6 paragraphs.
        XCTAssertEqual(Double(page.wordCount), 780, accuracy: 10)
    }
}

final class ReadTimeTests: XCTestCase {
    func testPapersOwnMinutesWinOverWords() {
        XCTAssertEqual(ReadTime.totalMinutes(publisherMinutes: 7, words: 230, wordsPerMinute: nil), 7)
        XCTAssertEqual(ReadTime.totalMinutes(publisherMinutes: nil, words: 1150, wordsPerMinute: nil), 5)
        XCTAssertEqual(ReadTime.totalMinutes(publisherMinutes: nil, words: 1200, wordsPerMinute: 300), 4)
        XCTAssertEqual(ReadTime.totalMinutes(publisherMinutes: nil, words: 40, wordsPerMinute: nil), 1)
        XCTAssertNil(ReadTime.totalMinutes(publisherMinutes: nil, words: nil, wordsPerMinute: 300))
    }

    func testLabelShowsProgressOnlyWhileUnderway() {
        XCTAssertEqual(ReadTime.label(total: 6, progress: nil, finished: false), "6 min")
        XCTAssertEqual(ReadTime.label(total: 6, progress: 0.01, finished: false), "6 min")
        XCTAssertEqual(ReadTime.label(total: 6, progress: 0.5, finished: false), "3/6 min")
        XCTAssertEqual(ReadTime.label(total: 6, progress: 0.95, finished: true), "6 min")
        XCTAssertNil(ReadTime.label(total: nil, progress: 0.5, finished: false))
    }

    func testPersonalSpeedNeedsEnoughReadingAndStaysSensible() {
        func entry(words: Int, seconds: Double) -> ReadingLog.Entry {
            var e = ReadingLog.Entry(url: "u\(words)", publicationRaw: "guardian", title: "t", openedAt: Date(), lastReadAt: Date())
            e.wordsRead = words
            e.seconds = seconds
            return e
        }
        XCTAssertNil(ReadTime.personalWordsPerMinute([entry(words: 1000, seconds: 300)]))
        XCTAssertEqual(ReadTime.personalWordsPerMinute([entry(words: 3000, seconds: 600)]), 300)
        XCTAssertEqual(ReadTime.personalWordsPerMinute([entry(words: 100_000, seconds: 600)]), ReadTime.speedRange.upperBound)
    }

    func testPageFacts() {
        XCTAssertEqual(ReadTime.isoMinutes("PT5M"), 5)
        XCTAssertEqual(ReadTime.isoMinutes("PT1H5M"), 65)
        XCTAssertEqual(ReadTime.isoMinutes("PT90S"), 2)
        XCTAssertNil(ReadTime.isoMinutes("5 minutes"))
        XCTAssertEqual(ReadTime.labelMinutes("6 min read"), 6)
        XCTAssertEqual(ReadTime.pageFacts(from: ["time": "PT4M", "words": "780"]), .init(minutes: 4, words: 780))
        XCTAssertEqual(ReadTime.pageFacts(from: ["label": "8 minutes", "words": NSNull()]), .init(minutes: 8, words: nil))
        XCTAssertNil(ReadTime.pageFacts(from: ["time": NSNull(), "words": NSNull(), "label": NSNull()]))
    }

    func testWordCountMatchesTheTracker() {
        XCTAssertEqual(WordCount.count("One two — three, 4 !"), 4)
        XCTAssertEqual(WordCount.count(html: "<p>Hola <b>món</b></p><p>adéu</p>"), 3)
    }

    func testAutoSaveOnlyWhenCrossingTenPercent() {
        XCTAssertTrue(ReadingTracker.crossesAutoSave(before: 50, after: 100, total: 1000))
        XCTAssertFalse(ReadingTracker.crossesAutoSave(before: 100, after: 200, total: 1000), "already past: unsaving sticks")
        XCTAssertFalse(ReadingTracker.crossesAutoSave(before: 0, after: 99, total: 1000))
        XCTAssertFalse(ReadingTracker.crossesAutoSave(before: 0, after: 0, total: 0))
    }
}

final class PrefetchOrderTests: XCTestCase {
    func testTopPerPaperTakesPapersInTurns() {
        let items: [(PublicationID, Int)] = [
            (.nyt, 1), (.nyt, 2), (.nyt, 3), (.economist, 1), (.nyt, 4), (.economist, 2), (.ara, 1),
        ]
        let top = PrefetchSettings.topPerPaper(items, perPaper: 2) { $0.0 }
        XCTAssertEqual(top.map { "\($0.0.rawValue)\($0.1)" }, ["economist1", "nyt1", "ara1", "economist2", "nyt2"])
    }
}

final class DiagnosticsTests: XCTestCase {
    func testKeepsTheNewestLinesOnly() {
        let d = Diagnostics(fileURL: nil)
        for i in 0..<(Diagnostics.maxLines + 5) { d.log(.app, "event \(i)") }
        let lines = d.allLines
        XCTAssertEqual(lines.count, Diagnostics.maxLines)
        XCTAssertTrue(lines.last?.hasSuffix("[app] event \(Diagnostics.maxLines + 4)") ?? false)
        XCTAssertTrue(lines.first?.hasSuffix("[app] event 5") ?? false)
    }

    func testURLsLoseSchemeAndQuery() {
        let url = URL(string: "https://www.economist.com/britain/2026/11/30/story?api-key=secret#x")
        XCTAssertEqual(Diagnostics.short(url), "economist.com/britain/2026/11/30/story")
        XCTAssertEqual(Diagnostics.short(nil), "?")
    }
}

final class ReaderPageTests: XCTestCase {
    func testImagesDecodeAsync() {
        XCTAssertEqual(
            NativeReaderPage.asyncImageDecoding(#"<p>a</p><img src="x.jpg"><IMG alt="b">"#),
            #"<p>a</p><img decoding="async" src="x.jpg"><img decoding="async" alt="b">"#
        )
        // Already set, or no image: unchanged.
        XCTAssertEqual(NativeReaderPage.asyncImageDecoding(#"<img decoding="sync" src="x">"#), #"<img decoding="sync" src="x">"#)
        XCTAssertEqual(NativeReaderPage.asyncImageDecoding("<p>imgur</p>"), "<p>imgur</p>")
    }
}
