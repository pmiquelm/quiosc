import Foundation

enum PublicationID: String, Codable, CaseIterable, Sendable {
    case economist
    case newYorker
    case nyt
    case guardian
    case ara
    /// Brian Potter's Substack newsletter (one feed, no sections).
    case constructionPhysics
    /// Anthropic's developer blog on building with Claude (one feed, no sections).
    case claudeDev
    /// Pages the owner shared to Quiosc from another app. No feed: see `AdHocImport`.
    case adHoc

    var displayName: String {
        switch self {
        case .economist: "The Economist"
        case .newYorker: "The New Yorker"
        case .nyt: "The New York Times"
        case .guardian: "The Guardian"
        case .ara: "Ara"
        case .constructionPhysics: "Construction Physics"
        case .claudeDev: "claude.dev"
        case .adHoc: "Ad hoc"
        }
    }

    /// Source badge on rows.
    var shortName: String {
        switch self {
        case .economist: "Economist"
        case .newYorker: "New Yorker"
        case .nyt: "NYT"
        case .guardian: "Guardian"
        case .ara: "Ara"
        case .constructionPhysics: "Construction Physics"
        case .claudeDev: "claude.dev"
        case .adHoc: "Ad hoc"
        }
    }

    /// The order of the Papers tab.
    /// The papers that have feeds, in the order of the Papers tab and Settings.
    static let papersOrder: [PublicationID] = [.economist, .newYorker, .nyt, .guardian, .ara, .constructionPhysics, .claudeDev]

    /// Every source of stories, shared pages last: the Papers tab and Usage.
    static let allOrder: [PublicationID] = papersOrder + [.adHoc]
}

struct ArticleDraft: Sendable, Equatable {
    var canonicalURL: URL
    var publication: PublicationID
    var title: String
    var standfirst: String
    var publishedAt: Date
    var section: String?
    var byline: String?
    var thumbnailURL: URL?
    /// Guardian Open Platform body only. Nil for every other source, including Guardian RSS.
    var guardianBodyHTML: String?
    /// Sanitized HTML from Ara’s RSS description. Nil for every other paper.
    var araBodyHTML: String?
    var feedURL: URL?
    var isHiddenByDefault: Bool = false
    /// Words in the article, when the source knows (Guardian API, Ara full text).
    var wordCount: Int? = nil
}

protocol ArticleSource: Sendable {
    var id: String { get }
    var publication: PublicationID { get }
    var mergePolicy: MergePolicy { get }
    /// `since` may be ignored in v1. Feeds are small enough to refetch whole and upsert.
    func fetch(since: Date?) async throws -> [ArticleDraft]
}

extension ArticleSource {
    var mergePolicy: MergePolicy { .feed }
}

/// Error descriptions never contain a URL, so an API key in a query string
/// cannot leak into `FeedSource.lastError` or the logs.
enum SourceError: Error, LocalizedError, Equatable {
    case notConfigured
    case http(Int)
    case network(Int)
    case badPayload

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Not configured"
        case .http(let status): "HTTP \(status)"
        case .network(let code): "Network error (\(code))"
        case .badPayload: "The feed could not be read"
        }
    }
}

struct SourceResult: Sendable {
    var sourceID: String
    var policy: MergePolicy
    var drafts: [ArticleDraft]
    var errorDescription: String?
}
