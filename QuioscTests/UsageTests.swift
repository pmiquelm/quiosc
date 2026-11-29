import XCTest
@testable import Quiosc

final class WordCountTests: XCTestCase {
    func testCountsWordsNotPunctuationOrTags() {
        XCTAssertEqual(WordCount.inText("One, two — three. 4 l’Ara"), 5)
        XCTAssertEqual(WordCount.inHTML("<p>Hello <b>world</b></p><p>again</p>"), 3)
        XCTAssertEqual(WordCount.inHTML(""), 0)
    }
}

@MainActor
final class ReadingLogTests: XCTestCase {
    func testOneEntryPerStoryAndWordsFilledInLater() {
        let log = ReadingLog(fileURL: nil)
        log.recordOpen(url: "https://a.example/1", publication: .nyt, title: "A", words: nil)
        log.recordOpen(url: "https://a.example/1", publication: .nyt, title: "A", words: nil)
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertFalse(log.hasWords(for: "https://a.example/1"))

        log.recordOpen(url: "https://a.example/1", publication: .nyt, title: "A", words: 900)
        log.recordOpen(url: "https://a.example/1", publication: .nyt, title: "A", words: 5)
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(log.entries.first?.words, 900)
    }

    func testSurvivesARelaunch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = ReadingLog(fileURL: file)
        first.recordOpen(url: "https://a.example/1", publication: .guardian, title: "A", words: 120)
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

    private func entry(_ url: String, _ p: PublicationID, _ at: Date, _ words: Int?) -> ReadingLog.Entry {
        .init(url: url, publicationRaw: p.rawValue, title: url, openedAt: at, words: words)
    }

    func testWeekGroupsByDayAndPaper() {
        let now = date(2026, 11, 29, 20)
        let entries = [
            entry("1", .nyt, date(2026, 11, 29, 9), 1000),
            entry("2", .nyt, date(2026, 11, 29, 10), nil),
            entry("3", .guardian, date(2026, 11, 29, 11), 500),
            entry("4", .ara, date(2026, 11, 23, 8), 300),
            entry("5", .ara, date(2026, 11, 22, 23), 999), // 7 days back: outside the week
        ]
        let s = UsageStats.compute(entries, period: .week, now: now, calendar: calendar)
        XCTAssertEqual(s.articles, 4)
        XCTAssertEqual(s.words, 1800)
        XCTAssertEqual(s.withoutWordCount, 1)
        XCTAssertEqual(s.start, date(2026, 11, 23, 0))
        XCTAssertEqual(s.end, date(2026, 11, 30, 0))
        XCTAssertEqual(s.buckets.count, 3)
        XCTAssertEqual(s.buckets.first?.publication, .ara)
        let nyt = s.buckets.first { $0.publication == .nyt }
        XCTAssertEqual(nyt?.articles, 2)
        XCTAssertEqual(nyt?.words, 1000)
        XCTAssertEqual(s.papers.map(\.publication), PublicationID.papersOrder)
        XCTAssertEqual(s.papers.first { $0.publication == .economist }?.articles, 0)
    }

    func testYearAndAllGroupByMonth() {
        let now = date(2026, 11, 29)
        let entries = [
            entry("1", .economist, date(2026, 11, 2), 2000),
            entry("2", .economist, date(2026, 11, 20), 1000),
            entry("3", .newYorker, date(2025, 12, 5), 4000),
            entry("4", .newYorker, date(2025, 3, 5), 4000),
        ]
        let year = UsageStats.compute(entries, period: .year, now: now, calendar: calendar)
        XCTAssertEqual(year.start, date(2025, 12, 1, 0))
        XCTAssertEqual(year.articles, 3)
        XCTAssertEqual(year.buckets.count, 2)
        XCTAssertEqual(year.buckets.last?.articles, 2)
        XCTAssertEqual(year.buckets.last?.words, 3000)

        let all = UsageStats.compute(entries, period: .all, now: now, calendar: calendar)
        XCTAssertEqual(all.start, date(2025, 3, 1, 0))
        XCTAssertEqual(all.articles, 4)
        XCTAssertEqual(all.words, 11000)
    }

    func testEmptyLog() {
        let s = UsageStats.compute([], period: .all, now: date(2026, 11, 29), calendar: calendar)
        XCTAssertEqual(s.articles, 0)
        XCTAssertTrue(s.buckets.isEmpty)
        XCTAssertEqual(s.start, date(2026, 11, 1, 0))
    }
}
