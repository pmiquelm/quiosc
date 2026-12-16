import Foundation

/// How a draft updates an existing row with the same canonical URL.
enum MergePolicy: Sendable {
    /// RSS: fill only what is empty. A later RSS pass must never blank or
    /// overwrite a field an API pass filled.
    case feed
    /// Guardian / NYT APIs: may replace title, standfirst, thumbnail, section, byline.
    case api
}

extension Article {
    /// Writes a field only when the value is different. Every refresh merges
    /// hundreds of drafts that are mostly unchanged; assigning the same value
    /// still marks the row changed, which made SwiftData rewrite it (Guardian
    /// bodies included) and every list redraw, several times per refresh.
    func merge(_ d: ArticleDraft, policy: MergePolicy) {
        switch policy {
        case .api:
            if !d.title.isEmpty { assignIfChanged(\.title, d.title) }
            if !d.standfirst.isEmpty { assignIfChanged(\.standfirst, d.standfirst) }
            if let t = d.thumbnailURL { assignIfChanged(\.thumbnailURL, t.absoluteString) }
            if let s = d.section, !s.isEmpty { assignIfChanged(\.section, s) }
            if let b = d.byline, !b.isEmpty { assignIfChanged(\.byline, b) }
        case .feed:
            if title.isEmpty { assignIfChanged(\.title, d.title) }
            if standfirst.isEmpty { assignIfChanged(\.standfirst, d.standfirst) }
            if thumbnailURL == nil { assignIfChanged(\.thumbnailURL, d.thumbnailURL?.absoluteString) }
            if section?.isEmpty ?? true { assignIfChanged(\.section, d.section) }
            if byline?.isEmpty ?? true { assignIfChanged(\.byline, d.byline) }
            if d.publication == .newYorker { assignIfChanged(\.isHiddenByDefault, d.isHiddenByDefault) }
        }
        // Bodies are only ever filled, never nilled.
        if let g = d.guardianBodyHTML, !g.isEmpty { assignIfChanged(\.guardianBodyHTML, g) }
        if let a = d.araBodyHTML, !a.isEmpty { assignIfChanged(\.araBodyHTML, a) }
        if let w = d.wordCount, w > 0, wordCount == nil || policy == .api { assignIfChanged(\.wordCount, w) }
    }

    private func assignIfChanged<V: Equatable>(_ key: ReferenceWritableKeyPath<Article, V>, _ value: V) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}
