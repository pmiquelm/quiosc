import Foundation
import SwiftData

struct FeedDefinition: Equatable {
    var url: String
    var publication: PublicationID
    var sectionName: String
    /// Chip on rows from this feed; nil for a front page.
    var chip: String?
    var enabledByDefault: Bool
    /// False for feeds added 2026-11-28 without a re-GET (the build machine
    /// could not reach the publishers). Off by default; Settings shows each
    /// one's live status after the owner turns it on and it refreshes.
    var verified: Bool = true
}

/// Default catalog. The `verified` URLs were re-fetched on 2026-11-02 and
/// returned RSS 2.0 with items that are articles from that section. The
/// unverified ones follow the same publisher's URL pattern and are off by
/// default: if one fails, Settings and Papers show its error; delete it here
/// rather than guess a replacement.
///
/// Deliberately absent: economist.com/latest (overlaps sections, huge
/// backlog), economist.com/the-world-this-week (not the paper), Ara's
/// numeric climate feed.
enum FeedCatalog {
    private static func economist(_ slug: String, _ name: String, on: Bool = false, verified: Bool = false) -> FeedDefinition {
        .init(url: "https://www.economist.com/\(slug)/rss.xml", publication: .economist, sectionName: name, chip: name, enabledByDefault: on, verified: verified)
    }

    private static func newYorker(_ path: String, _ name: String, on: Bool = false, verified: Bool = false) -> FeedDefinition {
        // No chip: the row's section comes from the item's own category.
        .init(url: "https://www.newyorker.com/feed/\(path)", publication: .newYorker, sectionName: name, chip: nil, enabledByDefault: on, verified: verified)
    }

    private static func nyt(_ name: String, _ label: String, chip: String?, on: Bool = false, verified: Bool = false) -> FeedDefinition {
        .init(url: "https://rss.nytimes.com/services/xml/rss/nyt/\(name).xml", publication: .nyt, sectionName: label, chip: chip, enabledByDefault: on, verified: verified)
    }

    private static func guardian(_ path: String, _ name: String, chip: String?, on: Bool = false, verified: Bool = false) -> FeedDefinition {
        .init(url: "https://www.theguardian.com/\(path)/rss", publication: .guardian, sectionName: name, chip: chip, enabledByDefault: on, verified: verified)
    }

    private static func ara(_ slug: String, _ name: String, chip: String?, on: Bool = false, verified: Bool = false) -> FeedDefinition {
        .init(url: "https://www.ara.cat/rss/\(slug)/", publication: .ara, sectionName: name, chip: chip, enabledByDefault: on, verified: verified)
    }

    static let defaults: [FeedDefinition] = [
        // The Economist
        economist("leaders", "Leaders", on: true, verified: true),
        economist("briefing", "Briefing", on: true, verified: true),
        economist("united-states", "United States"),
        economist("the-americas", "The Americas"),
        economist("asia", "Asia"),
        economist("china", "China"),
        economist("middle-east-and-africa", "Middle East & Africa"),
        economist("europe", "Europe", on: true, verified: true),
        economist("britain", "Britain"),
        economist("international", "International"),
        economist("business", "Business"),
        economist("finance-and-economics", "Finance & economics", on: true, verified: true),
        economist("science-and-technology", "Science & technology"),
        economist("culture", "Culture"),
        economist("graphic-detail", "Graphic detail"),
        economist("by-invitation", "By Invitation"),
        economist("special-report", "Special reports"),
        economist("obituary", "Obituary"),
        // The yearly forecast issue (guest essays such as party leaders' land
        // here, in no other section). Re-fetched 2026-11-30: RSS 2.0, 300 items.
        economist("the-world-ahead", "The World Ahead", on: true, verified: true),
        // The New Yorker (hide list in NewYorkerFilter applies to every feed)
        newYorker("everything", "Everything", on: true, verified: true),
        newYorker("news", "News"),
        newYorker("news/daily-comment", "Daily Comment"),
        newYorker("culture", "Culture"),
        newYorker("books", "Books"),
        newYorker("tech", "Tech"),
        newYorker("magazine/rss", "This week’s magazine"),
        newYorker("humor", "Humor"),
        newYorker("cartoons/daily-cartoon", "Daily Cartoon"),
        // The New York Times
        nyt("HomePage", "Home Page", chip: nil, on: true, verified: true),
        nyt("World", "World", chip: "World", on: true, verified: true),
        nyt("Africa", "Africa", chip: "Africa"),
        nyt("Americas", "Americas", chip: "Americas"),
        nyt("AsiaPacific", "Asia Pacific", chip: "Asia"),
        nyt("Europe", "Europe", chip: "Europe"),
        nyt("MiddleEast", "Middle East", chip: "Middle East"),
        nyt("US", "U.S.", chip: "U.S.", verified: true),
        nyt("Politics", "Politics", chip: "Politics"),
        nyt("NYRegion", "New York", chip: "N.Y."),
        nyt("Business", "Business", chip: "Business"),
        nyt("Economy", "Economy", chip: "Economy"),
        nyt("Technology", "Technology", chip: "Tech"),
        nyt("Science", "Science", chip: "Science"),
        nyt("Climate", "Climate", chip: "Climate"),
        nyt("Health", "Health", chip: "Health"),
        nyt("Well", "Well", chip: "Well"),
        nyt("Upshot", "The Upshot", chip: "Upshot"),
        nyt("Opinion", "Opinion", chip: "Opinion", on: true, verified: true),
        nyt("Arts", "Arts", chip: "Arts"),
        nyt("Books", "Books", chip: "Books"),
        nyt("Movies", "Movies", chip: "Movies"),
        nyt("Theater", "Theater", chip: "Theater"),
        nyt("FashionandStyle", "Style", chip: "Style"),
        nyt("DiningandWine", "Food", chip: "Food"),
        nyt("Travel", "Travel", chip: "Travel"),
        nyt("Magazine", "Magazine", chip: "Magazine"),
        nyt("Sports", "Sports", chip: "Sports"),
        nyt("Obituaries", "Obituaries", chip: "Obituaries"),
        nyt("MostViewed", "Most popular", chip: nil),
        // The Guardian
        guardian("international", "International", chip: nil, on: true, verified: true),
        guardian("world", "World", chip: "World", on: true, verified: true),
        guardian("world/europe-news", "Europe", chip: "Europe"),
        guardian("uk-news", "UK", chip: "UK", on: true, verified: true),
        guardian("us-news", "US", chip: "US", on: true, verified: true),
        guardian("australia-news", "Australia", chip: "Australia"),
        guardian("politics", "UK politics", chip: "Politics"),
        guardian("global-development", "Global development", chip: "Development"),
        guardian("commentisfree", "Opinion", chip: "Opinion", on: true, verified: true),
        guardian("news/series/the-long-read", "The long read", chip: "Long read"),
        guardian("environment", "Environment", chip: "Environment"),
        guardian("business", "Business", chip: "Business"),
        guardian("money", "Money", chip: "Money"),
        guardian("technology", "Technology", chip: "Tech"),
        guardian("science", "Science", chip: "Science"),
        guardian("society", "Society", chip: "Society"),
        guardian("education", "Education", chip: "Education"),
        guardian("law", "Law", chip: "Law"),
        guardian("media", "Media", chip: "Media"),
        guardian("culture", "Culture", chip: "Culture"),
        guardian("books", "Books", chip: "Books"),
        guardian("film", "Film", chip: "Film"),
        guardian("music", "Music", chip: "Music"),
        guardian("tv-and-radio", "TV & radio", chip: "TV"),
        guardian("artanddesign", "Art & design", chip: "Art"),
        guardian("stage", "Stage", chip: "Stage"),
        guardian("lifeandstyle", "Life & style", chip: "Life"),
        guardian("food", "Food", chip: "Food"),
        guardian("travel", "Travel", chip: "Travel"),
        guardian("sport", "Sport", chip: "Sport"),
        guardian("football", "Football", chip: "Football"),
        // Ara
        ara("latest", "Últimes", chip: nil, on: true, verified: true),
        ara("internacional", "Internacional", chip: "Internacional", on: true, verified: true),
        ara("politica", "Política", chip: "Política", on: true, verified: true),
        ara("economia", "Economia", chip: "Economia", on: true, verified: true),
        ara("societat", "Societat", chip: "Societat"),
        ara("opinio", "Opinió", chip: "Opinió", on: true, verified: true),
        ara("cultura", "Cultura", chip: "Cultura", on: true, verified: true),
        ara("llegim", "Llegim", chip: "Llegim"),
        ara("media", "Mèdia", chip: "Mèdia"),
        ara("estils", "Estils", chip: "Estils"),
        ara("criatures", "Criatures", chip: "Criatures"),
        ara("esports", "Esports", chip: "Esports"),
        // Construction Physics (Substack). Fetched 2026-12-10: RSS 2.0, 20
        // items, each a post; the image is an `enclosure`.
        .init(url: "https://www.construction-physics.com/feed", publication: .constructionPhysics,
              sectionName: "All posts", chip: nil, enabledByDefault: true, verified: true),
        // claude.dev, Anthropic's developer blog. Fetched 2026-12-19: RSS 2.0,
        // 24 items, `dc:creator` byline, one `category` (Playbooks,
        // Engineering…) that becomes the row's section. No images.
        .init(url: "https://claude.dev/rss.xml", publication: .claudeDev,
              sectionName: "All posts", chip: nil, enabledByDefault: true, verified: true),
    ]

    static func definition(for url: String) -> FeedDefinition? {
        defaults.first { $0.url == url }
    }

    /// Guardian section ids for the keyed search: the enabled Guardian section
    /// feeds, minus `international` (it has no confirmed section id).
    static func guardianSectionIDs(from feeds: [FeedSource]) -> [String] {
        feeds.compactMap { feed in
            guard feed.enabled, feed.publication == .guardian,
                  let url = URL(string: feed.url), url.host == "www.theguardian.com" else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 2, parts[1] == "rss", parts[0] != "international" else { return nil }
            return parts[0]
        }
    }

    /// Inserts catalog rows that are missing and keeps names and order in
    /// step with the catalog. Never changes `enabled` on an existing row:
    /// that is the owner's choice.
    @MainActor
    static func seed(into context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<FeedSource>())
        let existing = Dictionary(rows.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, def) in defaults.enumerated() {
            if let row = existing[def.url] {
                if row.sortOrder != index { row.sortOrder = index }
                if row.sectionName != def.sectionName { row.sectionName = def.sectionName }
                if row.chip != def.chip { row.chip = def.chip }
            } else {
                context.insert(FeedSource(
                    url: def.url,
                    publicationRaw: def.publication.rawValue,
                    sectionName: def.sectionName,
                    chip: def.chip,
                    enabled: def.enabledByDefault,
                    sortOrder: index
                ))
            }
        }
        if context.hasChanges { try context.save() }
    }
}
