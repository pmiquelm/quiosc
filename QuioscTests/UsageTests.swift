import WebKit
import XCTest
@testable import Quiosc

@MainActor
final class ReadingLogTests: XCTestCase {
    private let url = "https://a.example/1"

    func testOneEntryPerStoryAndWordsReadOnlyGoUp() {
        let log = ReadingLog(fileURL: nil)
        log.begin(url: url, publication: .nyt, title: "A")
        log.begin(url: url, publication: .nyt, title: "A")
        XCTAssertEqual(log.entries.count, 1)

        log.record(url: url, seconds: 2, wordsRead: 300, totalWords: 1000)
        log.record(url: url, seconds: 2, wordsRead: 100, totalWords: 1000) // scrolled back up
        let e = log.entries[0]
        XCTAssertEqual(e.wordsRead, 300)
        XCTAssertEqual(e.seconds, 4)
        XCTAssertEqual(e.totalWords, 1000)
        XCTAssertEqual(e.progress ?? 0, 0.3, accuracy: 0.0001)
        XCTAssertFalse(e.isFinished)
    }

    func testWordsAndTimeAreBookedOnTheDayTheyHappen() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 22))!
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        let log = ReadingLog(fileURL: nil)
        log.begin(url: url, publication: .economist, title: "A", at: monday)
        log.record(url: url, seconds: 60, wordsRead: 200, totalWords: 1000, at: monday, calendar: calendar)
        log.record(url: url, seconds: 90, wordsRead: 950, totalWords: 1000, at: tuesday, calendar: calendar)
        let days = log.entries[0].days
        XCTAssertEqual(days.map(\.wordsRead), [200, 750])
        XCTAssertEqual(days.map(\.seconds), [60, 90])
        XCTAssertTrue(log.entries[0].isFinished)
    }

    func testAbandonedOnlyAfterADay() {
        let opened = Date(timeIntervalSince1970: 1_800_000_000)
        let log = ReadingLog(fileURL: nil)
        log.begin(url: url, publication: .guardian, title: "A", at: opened)
        log.record(url: url, seconds: 30, wordsRead: 100, totalWords: 1000, at: opened)
        let e = log.entries[0]
        XCTAssertFalse(e.isAbandoned(now: opened.addingTimeInterval(3600)))
        XCTAssertTrue(e.isAbandoned(now: opened.addingTimeInterval(25 * 3600)))
    }

    func testSurvivesARelaunch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = ReadingLog(fileURL: file)
        first.begin(url: url, publication: .guardian, title: "A")
        first.record(url: url, seconds: 12.5, wordsRead: 120, totalWords: 400)
        first.saveNow()
        let second = ReadingLog(fileURL: file)
        XCTAssertEqual(second.entries, first.entries)
        second.clear()
        XCTAssertTrue(ReadingLog(fileURL: file).entries.isEmpty)
    }
}

final class UsageStatsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func entry(
        _ url: String, _ p: PublicationID, _ at: Date,
        total: Int?, read: Int = 0, seconds: Double = 0, lastRead: Date? = nil
    ) -> ReadingLog.Entry {
        var e = ReadingLog.Entry(url: url, publicationRaw: p.rawValue, title: url, openedAt: at, lastReadAt: lastRead ?? at, totalWords: total)
        e.wordsRead = read
        e.seconds = seconds
        if read > 0 || seconds > 0 {
            e.days = [.init(date: calendar.startOfDay(for: at), wordsRead: read, seconds: seconds)]
        }
        return e
    }

    func testWeekTotalsAndStatuses() {
        let now = date(2026, 11, 29, 20)
        let entries = [
            entry("1", .nyt, date(2026, 11, 29, 9), total: 1000, read: 1000, seconds: 240),
            entry("2", .nyt, date(2026, 11, 29, 10), total: nil, seconds: 30),
            entry("3", .guardian, date(2026, 11, 29, 11), total: 500, read: 100, seconds: 60), // in progress
            entry("4", .ara, date(2026, 11, 23, 8), total: 800, read: 200, seconds: 60),       // abandoned
            entry("5", .ara, date(2026, 11, 22, 23), total: 999, read: 999, seconds: 300),     // before the week
        ]
        let s = UsageStats.compute(entries, period: .week, now: now, calendar: calendar)
        XCTAssertEqual(s.totals.stories, 4)
        XCTAssertEqual(s.totals.wordsRead, 1300)
        XCTAssertEqual(s.totals.seconds, 390)
        XCTAssertEqual(s.totals.finished, 1)
        XCTAssertEqual(s.totals.inProgress, 1)
        XCTAssertEqual(s.totals.abandoned, 1)
        XCTAssertEqual(s.totals.withoutText, 1)
        XCTAssertEqual(s.totals.finishRate ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(s.abandoned.map(\.url), ["4"])
        XCTAssertEqual(s.start, date(2026, 11, 23, 0))
        XCTAssertEqual(s.end, date(2026, 11, 30, 0))
        XCTAssertEqual(s.buckets.first?.publication, .ara)
        XCTAssertEqual(s.buckets.first { $0.publication == .nyt }?.totals.stories, 2)
        XCTAssertEqual(s.papers.map(\.publication), PublicationID.papersOrder)
        XCTAssertEqual(s.papers.first { $0.publication == .economist }?.totals.stories, 0)
    }

    func testReadingOnALaterDayCountsThatDay() {
        let now = date(2026, 11, 29, 20)
        var e = entry("1", .economist, date(2026, 10, 1), total: 2000)
        e.days = [.init(date: date(2026, 11, 28, 0), wordsRead: 500, seconds: 120)]
        let s = UsageStats.compute([e], period: .week, now: now, calendar: calendar)
        XCTAssertEqual(s.totals.stories, 0, "opened before the week")
        XCTAssertEqual(s.totals.wordsRead, 500)
        XCTAssertEqual(s.totals.wordsPerMinute, 250)
    }

    func testYearAndAllGroupByMonth() {
        let now = date(2026, 11, 29)
        let entries = [
            entry("1", .economist, date(2026, 11, 2), total: 2000, read: 2000),
            entry("2", .economist, date(2026, 11, 20), total: 1000, read: 1000),
            entry("3", .newYorker, date(2025, 12, 5), total: 4000, read: 4000),
            entry("4", .newYorker, date(2025, 3, 5), total: 4000, read: 4000),
        ]
        let year = UsageStats.compute(entries, period: .year, now: now, calendar: calendar)
        XCTAssertEqual(year.start, date(2025, 12, 1, 0))
        XCTAssertEqual(year.totals.stories, 3)
        XCTAssertEqual(year.buckets.count, 2)
        XCTAssertEqual(year.buckets.last?.totals.wordsRead, 3000)

        let all = UsageStats.compute(entries, period: .all, now: now, calendar: calendar)
        XCTAssertEqual(all.start, date(2025, 3, 1, 0))
        XCTAssertEqual(all.totals.wordsRead, 11000)
    }

    func testEmptyLog() {
        let s = UsageStats.compute([], period: .all, now: date(2026, 11, 29), calendar: calendar)
        XCTAssertEqual(s.totals.stories, 0)
        XCTAssertTrue(s.buckets.isEmpty)
        XCTAssertEqual(s.start, date(2026, 11, 1, 0))
    }
}

/// The measuring scripts, run in a real web view.
@MainActor
final class ReadingTrackerScriptTests: XCTestCase {
    private final class Loader: NSObject, WKNavigationDelegate {
        var done: XCTestExpectation?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.fulfill() }
    }

    private let loader = Loader()

    private func load(_ html: String) async -> WKWebView {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        view.navigationDelegate = loader
        let done = expectation(description: "loaded")
        loader.done = done
        view.loadHTMLString(html, baseURL: nil)
        // The first page also starts the web engine, which can take a while on CI.
        await fulfillment(of: [done], timeout: 60)
        return view
    }

    /// A web view outside a window can apply a page-side `scrollTo` and then
    /// put it back when the native scroll view syncs (flaky on CI, on main
    /// and here, 2026-11-30). So scroll both the native view and the page,
    /// and wait until the page reports that offset twice in a row.
    private func scroll(_ view: WKWebView, to y: Int) async {
        var settled = 0
        for _ in 0..<60 {
            let at = try? await view.evaluateJavaScript("document.body.offsetHeight; window.scrollY") as? NSNumber
            if let at, abs(at.intValue - y) <= 1 {
                settled += 1
            } else {
                // Both sides, so neither can put the other back.
                settled = 0
                view.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                _ = try? await view.evaluateJavaScript("window.scrollTo(0, \(y)); 0")
            }
            if settled >= 2 { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("page did not scroll to \(y)")
    }

    private func paragraphs(_ n: Int, prefix: String) -> String {
        (0..<n).map { i in "<p>\(prefix) \(i) has exactly six words</p>" }.joined()
    }

    /// Like our reader page: one CSS pixel per point. Without the viewport
    /// tag WebKit lays a page out 980 wide and scales it down, so the window
    /// would be about 1000 CSS pixels tall rather than 400.
    private let style = """
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>body{margin:0} p{margin:0;height:100px}</style>
    """

    func testDocumentCountsOnlyTheArticle() async throws {
        let view = await load("""
        <html><head>\(style)</head><body>
        <h1>A headline of five words</h1>
        <article><ul><li><p>one two three</p></li></ul><p>four — five</p></article>
        <footer>Read on the site, not counted</footer>
        </body></html>
        """)
        let m = await ReadingTracker.evaluate(ReadingTracker.documentScript, in: view, world: .page)
        XCTAssertEqual(m, ReadingTracker.Measure(read: 5, total: 5))
    }

    func testDocumentReadIsWhatHasBeenOnScreen() async throws {
        let view = await load("<html><head>\(style)</head><body><article>\(paragraphs(20, prefix: "Line"))</article></body></html>")
        let top = await ReadingTracker.evaluate(ReadingTracker.documentScript, in: view, world: .page)
        XCTAssertEqual(top?.total, 120)
        XCTAssertEqual(top?.read, 24, "four 100-point paragraphs fit in 400 points")
        await scroll(view, to: 1000)
        let lower = await ReadingTracker.evaluate(ReadingTracker.documentScript, in: view, world: .page)
        XCTAssertEqual(lower?.read, 84)
    }

    func testLivePageIgnoresWhatFollowsTheStory() async throws {
        let story = paragraphs(10, prefix: "Story")
        let view = await load("""
        <html><head>\(style)</head><body>
        <nav><p>Home</p><p>World</p><p>Opinion</p></nav>
        <main>\(story)</main>
        <aside>\(paragraphs(30, prefix: "More stories"))</aside>
        </body></html>
        """)
        let page = ReaderExtractor.Page(title: "T", byline: nil, siteName: nil, lang: nil, bodyHTML: story)
        let script = ReadingTracker.liveScript(page)
        let top = await ReadingTracker.evaluate(script, in: view, world: .defaultClient)
        XCTAssertEqual(top?.total, 60)
        XCTAssertEqual(top?.read, 6, "the nav takes 300 points, then one story paragraph")
        await scroll(view, to: 900) // past the story, into "more stories"
        let end = await ReadingTracker.evaluate(script, in: view, world: .defaultClient)
        XCTAssertEqual(end?.read, 60)
    }

    func testLivePageThatDoesNotMatchTheCopyGivesNothing() async throws {
        let view = await load("<html><body>\(paragraphs(10, prefix: "Other"))</body></html>")
        let page = ReaderExtractor.Page(title: "T", byline: nil, siteName: nil, lang: nil, bodyHTML: paragraphs(10, prefix: "Story"))
        let m = await ReadingTracker.evaluate(ReadingTracker.liveScript(page), in: view, world: .defaultClient)
        XCTAssertNil(m)
    }

    func testJSONStringEscapes() {
        XCTAssertEqual(ReadingTracker.jsonString("a\"b\n\u{2028}"), "\"a\\\"b\\n\\u2028\"")
    }
}
