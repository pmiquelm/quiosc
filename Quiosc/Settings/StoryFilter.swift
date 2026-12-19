import Foundation

/// The owner's story filters, from Settings. Lists apply them in memory on
/// top of `@Query`, so changing a filter is instant and never deletes a row:
/// turn it back off and the stories are there again.
enum FilterSettings {
    /// Papers left out of Today. They still have their own page under Papers.
    static let todayExcludedKey = "filter.todayExcludedPapers"
    /// Muted words and phrases, one per line.
    static let mutedWordsKey = "filter.mutedWords"
    /// Today shows stories from this many days back, at most 14. Older
    /// stories each paper keeps (its newest 10) show only on its own page.
    static let todayMaxDaysKey = "filter.todayMaxDays"
    /// New Yorker podcasts, cartoons, humor, festival, video, listings, gift guides.
    static let hideNewYorkerExtrasKey = "filter.hideNewYorkerExtras"
    /// Today's Unread button, remembered.
    static let unreadOnlyKey = "filter.todayUnreadOnly"

    static let dayChoices = [1, 2, 3, 7, 14]
    static let defaultMaxDays = 14

    static func encode(_ papers: Set<PublicationID>) -> String {
        papers.map(\.rawValue).sorted().joined(separator: ",")
    }

    static func decodePapers(_ raw: String) -> Set<PublicationID> {
        Set(raw.split(separator: ",").compactMap { PublicationID(rawValue: String($0)) })
    }

    static func decodeWords(_ raw: String) -> [String] {
        raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func encodeWords(_ words: [String]) -> String {
        words.joined(separator: "\n")
    }

    /// The current settings, for code with no SwiftUI view (the prefetcher).
    static func current(disabledSources: Set<String>) -> StoryFilter {
        let d = UserDefaults.standard
        return StoryFilter(
            excludedFromToday: decodePapers(d.string(forKey: todayExcludedKey) ?? ""),
            disabledSources: disabledSources,
            mutedWords: decodeWords(d.string(forKey: mutedWordsKey) ?? ""),
            todayMaxDays: d.object(forKey: todayMaxDaysKey) as? Int ?? defaultMaxDays,
            hideNewYorkerExtras: d.object(forKey: hideNewYorkerExtrasKey) as? Bool ?? true
        )
    }
}

struct StoryFilter {
    var excludedFromToday: Set<PublicationID> = []
    /// URLs of feeds the owner turned off. A story first seen through one of
    /// them is hidden, even if another feed also carried it.
    var disabledSources: Set<String> = []
    var mutedWords: [String] = [] {
        didSet { mutedPatterns = Self.compile(mutedWords) }
    }
    var todayMaxDays: Int = FilterSettings.defaultMaxDays
    var hideNewYorkerExtras = true

    private var mutedPatterns: [NSRegularExpression] = []

    init(
        excludedFromToday: Set<PublicationID> = [],
        disabledSources: Set<String> = [],
        mutedWords: [String] = [],
        todayMaxDays: Int = FilterSettings.defaultMaxDays,
        hideNewYorkerExtras: Bool = true
    ) {
        self.excludedFromToday = excludedFromToday
        self.disabledSources = disabledSources
        self.mutedWords = mutedWords
        self.todayMaxDays = todayMaxDays
        self.hideNewYorkerExtras = hideNewYorkerExtras
        self.mutedPatterns = Self.compile(mutedWords)
    }

    enum Place { case today, paper }

    func allows(
        publication: PublicationID?,
        sourceID: String,
        title: String,
        standfirst: String,
        publishedAt: Date,
        isHiddenByDefault: Bool,
        isSaved: Bool,
        in place: Place,
        now: Date = Date()
    ) -> Bool {
        if disabledSources.contains(sourceID) { return false }
        if isMuted(title) || isMuted(standfirst) { return false }
        guard place == .today else { return true }
        // Shared pages are the owner's own picks, kept in Saved and Papers › Ad hoc, not news.
        if publication == .adHoc { return false }
        if let publication, excludedFromToday.contains(publication) { return false }
        if hideNewYorkerExtras, isHiddenByDefault { return false }
        if !isSaved, publishedAt < now.addingTimeInterval(-Double(min(todayMaxDays, FilterSettings.defaultMaxDays)) * 86_400) {
            return false
        }
        return true
    }

    func allows(_ article: Article, in place: Place, now: Date = Date()) -> Bool {
        allows(
            publication: article.publication,
            sourceID: article.sourceID,
            title: article.title,
            standfirst: article.standfirst,
            publishedAt: article.publishedAt,
            isHiddenByDefault: article.isHiddenByDefault,
            isSaved: article.isSaved,
            in: place,
            now: now
        )
    }

    /// Whole words or phrases, ignoring case and accents: "war" mutes
    /// "War in…" but not "award"; "Barça" also mutes "Barca".
    func isMuted(_ text: String) -> Bool {
        guard !mutedPatterns.isEmpty, !text.isEmpty else { return false }
        let folded = Self.fold(text)
        let range = NSRange(folded.startIndex..., in: folded)
        return mutedPatterns.contains { $0.firstMatch(in: folded, range: range) != nil }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func compile(_ words: [String]) -> [NSRegularExpression] {
        words.compactMap { word in
            let folded = fold(word.trimmingCharacters(in: .whitespaces))
            guard !folded.isEmpty else { return nil }
            return try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: folded) + "\\b")
        }
    }
}

/// Today's search box. Every word typed must appear somewhere in the
/// headline, standfirst, byline, section or paper name, ignoring case and
/// accents ("badenoch economist", "barca"). Searches every stored story,
/// read or not, whatever Today's filters say: the point is to find it.
struct ArticleSearch {
    let terms: [String]

    init(_ query: String) {
        terms = Self.fold(query)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    var isEmpty: Bool { terms.isEmpty }

    func matches(title: String, standfirst: String, byline: String?, section: String?, publication: PublicationID?) -> Bool {
        guard !terms.isEmpty else { return true }
        let haystack = Self.fold([
            title, standfirst, byline ?? "", section ?? "",
            publication?.displayName ?? "", publication?.shortName ?? "",
        ].joined(separator: " "))
        return terms.allSatisfy { haystack.contains($0) }
    }

    func matches(_ article: Article) -> Bool {
        matches(title: article.title, standfirst: article.standfirst, byline: article.byline,
                section: article.section, publication: article.publication)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
