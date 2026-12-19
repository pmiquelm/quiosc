import XCTest
@testable import Quiosc

final class StoryFilterTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func allows(
        _ filter: StoryFilter,
        publication: PublicationID = .guardian,
        source: String = "feed",
        title: String = "A headline",
        standfirst: String = "",
        daysOld: Double = 0,
        hidden: Bool = false,
        saved: Bool = false,
        in place: StoryFilter.Place = .today
    ) -> Bool {
        filter.allows(
            publication: publication, sourceID: source, title: title, standfirst: standfirst,
            publishedAt: now.addingTimeInterval(-daysOld * 86_400), isHiddenByDefault: hidden,
            isSaved: saved, in: place, now: now
        )
    }

    func testDefaultFilterShowsEverythingButNewYorkerExtras() {
        let filter = StoryFilter()
        XCTAssertTrue(allows(filter, daysOld: 13))
        XCTAssertFalse(allows(filter, publication: .newYorker, hidden: true))
        XCTAssertTrue(allows(StoryFilter(hideNewYorkerExtras: false), publication: .newYorker, hidden: true))
    }

    func testPaperLeftOutOfTodayStillOnItsOwnPage() {
        let filter = StoryFilter(excludedFromToday: [.nyt])
        XCTAssertFalse(allows(filter, publication: .nyt))
        XCTAssertTrue(allows(filter, publication: .nyt, in: .paper))
        XCTAssertTrue(allows(filter, publication: .ara))
    }

    func testSharedPagesStayOutOfToday() {
        let filter = StoryFilter()
        XCTAssertFalse(allows(filter, publication: .adHoc, saved: true))
        XCTAssertTrue(allows(filter, publication: .adHoc, saved: true, in: .paper))
    }

    func testTurnedOffSectionHidesEverywhere() {
        let filter = StoryFilter(disabledSources: ["off"])
        XCTAssertFalse(allows(filter, source: "off"))
        XCTAssertFalse(allows(filter, source: "off", in: .paper))
        XCTAssertTrue(allows(filter, source: "on"))
    }

    func testMaxAgeKeepsSavedStories() {
        let filter = StoryFilter(todayMaxDays: 2)
        XCTAssertTrue(allows(filter, daysOld: 1.5))
        XCTAssertFalse(allows(filter, daysOld: 3))
        XCTAssertTrue(allows(filter, daysOld: 3, saved: true))
        XCTAssertTrue(allows(filter, daysOld: 3, in: .paper))
        // Older than two weeks (a paper's kept newest 10): its own page only.
        XCTAssertFalse(allows(StoryFilter(), daysOld: 30))
        XCTAssertTrue(allows(StoryFilter(), daysOld: 30, in: .paper))
    }

    func testMutedWordsAreWholeWordsIgnoringCaseAndAccents() {
        let filter = StoryFilter(mutedWords: ["war", "Barça", "royal family"])
        XCTAssertFalse(allows(filter, title: "The War in Ukraine"))
        XCTAssertTrue(allows(filter, title: "An award for the best novel"))
        XCTAssertFalse(allows(filter, title: "El Barca guanya"))
        XCTAssertFalse(allows(filter, title: "Fine", standfirst: "News from the Royal Family today"))
        XCTAssertFalse(allows(filter, title: "Trump’s war", in: .paper))
    }

    func testWordListRoundTrips() {
        let raw = FilterSettings.encodeWords(["one", "two words"])
        XCTAssertEqual(FilterSettings.decodeWords(raw + "\n\n  "), ["one", "two words"])
        XCTAssertEqual(FilterSettings.decodePapers(FilterSettings.encode([.nyt, .ara])), [.nyt, .ara])
    }
}

final class CatalogChoiceTests: XCTestCase {
    func testOnlyVerifiedFeedsAreOnByDefault() {
        for def in FeedCatalog.defaults where def.enabledByDefault {
            XCTAssertTrue(def.verified, def.url)
        }
    }

    func testEveryPaperOffersSeveralSections() {
        // A newsletter or blog is one feed; only the papers have sections.
        for publication in PublicationID.papersOrder where ![.constructionPhysics, .claudeDev].contains(publication) {
            XCTAssertGreaterThan(FeedCatalog.defaults.filter { $0.publication == publication }.count, 5, publication.rawValue)
        }
    }
}

final class ArticleSearchTests: XCTestCase {
    private func matches(_ query: String, title: String = "Britain needs to prepare for the next shock, says Kemi Badenoch",
                         standfirst: String = "Greater resilience is needed", byline: String? = nil,
                         section: String? = "The World Ahead", publication: PublicationID? = .economist) -> Bool {
        ArticleSearch(query).matches(title: title, standfirst: standfirst, byline: byline, section: section, publication: publication)
    }

    func testEveryWordMustAppearAnywhere() {
        XCTAssertTrue(matches("badenoch"))
        XCTAssertTrue(matches("Badenoch economist"))
        XCTAssertTrue(matches("world ahead resilience"))
        XCTAssertFalse(matches("badenoch guardian"))
    }

    func testIgnoresCaseAndAccents() {
        XCTAssertTrue(matches("barca", title: "El Barça guanya"))
        XCTAssertTrue(matches("BARÇA", title: "el barca guanya"))
    }

    func testBlankQueryIsNotASearch() {
        XCTAssertTrue(ArticleSearch("   ").isEmpty)
        XCTAssertFalse(ArticleSearch(" x ").isEmpty)
    }
}
