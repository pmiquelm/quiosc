import Foundation
import SwiftData

struct FeedDefinition: Equatable {
    var url: String
    var publication: PublicationID
    var sectionName: String
    /// Chip on rows from this feed; nil for a front page.
    var chip: String?
    var enabledByDefault: Bool
}

/// Default catalog. Every URL here was re-fetched on 2026-11-02 and returned
/// RSS 2.0 with items that are articles from that section. Publishers change
/// feeds: re-GET before changing this list, and never replace a dead feed
/// with a guessed URL.
///
/// Deliberately absent: economist.com/latest (overlaps sections, huge
/// backlog), economist.com/the-world-this-week (not the paper), Ara's
/// numeric climate feed, and Ara sections that were not individually checked.
enum FeedCatalog {
    static let defaults: [FeedDefinition] = [
        // The Economist
        .init(url: "https://www.economist.com/leaders/rss.xml", publication: .economist, sectionName: "Leaders", chip: "Leaders", enabledByDefault: true),
        .init(url: "https://www.economist.com/briefing/rss.xml", publication: .economist, sectionName: "Briefing", chip: "Briefing", enabledByDefault: true),
        .init(url: "https://www.economist.com/finance-and-economics/rss.xml", publication: .economist, sectionName: "Finance & economics", chip: "Finance & economics", enabledByDefault: true),
        .init(url: "https://www.economist.com/europe/rss.xml", publication: .economist, sectionName: "Europe", chip: "Europe", enabledByDefault: true),
        // The New Yorker (hide list in NewYorkerFilter)
        .init(url: "https://www.newyorker.com/feed/everything", publication: .newYorker, sectionName: "Everything", chip: nil, enabledByDefault: true),
        // The New York Times
        .init(url: "https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml", publication: .nyt, sectionName: "Home Page", chip: nil, enabledByDefault: true),
        .init(url: "https://rss.nytimes.com/services/xml/rss/nyt/World.xml", publication: .nyt, sectionName: "World", chip: "World", enabledByDefault: true),
        .init(url: "https://rss.nytimes.com/services/xml/rss/nyt/Opinion.xml", publication: .nyt, sectionName: "Opinion", chip: "Opinion", enabledByDefault: true),
        .init(url: "https://rss.nytimes.com/services/xml/rss/nyt/US.xml", publication: .nyt, sectionName: "U.S.", chip: "U.S.", enabledByDefault: false),
        // The Guardian
        .init(url: "https://www.theguardian.com/international/rss", publication: .guardian, sectionName: "International", chip: nil, enabledByDefault: true),
        .init(url: "https://www.theguardian.com/world/rss", publication: .guardian, sectionName: "World", chip: "World", enabledByDefault: true),
        .init(url: "https://www.theguardian.com/uk-news/rss", publication: .guardian, sectionName: "UK", chip: "UK", enabledByDefault: true),
        .init(url: "https://www.theguardian.com/us-news/rss", publication: .guardian, sectionName: "US", chip: "US", enabledByDefault: true),
        .init(url: "https://www.theguardian.com/commentisfree/rss", publication: .guardian, sectionName: "Opinion", chip: "Opinion", enabledByDefault: true),
        // Ara
        .init(url: "https://www.ara.cat/rss/latest/", publication: .ara, sectionName: "Últimes", chip: nil, enabledByDefault: true),
        .init(url: "https://www.ara.cat/rss/internacional/", publication: .ara, sectionName: "Internacional", chip: "Internacional", enabledByDefault: true),
        .init(url: "https://www.ara.cat/rss/politica/", publication: .ara, sectionName: "Política", chip: "Política", enabledByDefault: true),
        .init(url: "https://www.ara.cat/rss/economia/", publication: .ara, sectionName: "Economia", chip: "Economia", enabledByDefault: true),
        .init(url: "https://www.ara.cat/rss/opinio/", publication: .ara, sectionName: "Opinió", chip: "Opinió", enabledByDefault: true),
        .init(url: "https://www.ara.cat/rss/cultura/", publication: .ara, sectionName: "Cultura", chip: "Cultura", enabledByDefault: true),
    ]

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

    /// Inserts catalog rows that are missing. Never re-enables a row the owner turned off.
    @MainActor
    static func seed(into context: ModelContext) throws {
        let existing = Set(try context.fetch(FetchDescriptor<FeedSource>()).map(\.url))
        for (index, def) in defaults.enumerated() where !existing.contains(def.url) {
            context.insert(FeedSource(
                url: def.url,
                publicationRaw: def.publication.rawValue,
                sectionName: def.sectionName,
                chip: def.chip,
                enabled: def.enabledByDefault,
                sortOrder: index
            ))
        }
        if context.hasChanges { try context.save() }
    }
}
