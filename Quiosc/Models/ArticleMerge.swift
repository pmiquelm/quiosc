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
    func merge(_ d: ArticleDraft, policy: MergePolicy) {
        switch policy {
        case .api:
            if !d.title.isEmpty { title = d.title }
            if !d.standfirst.isEmpty { standfirst = d.standfirst }
            if let t = d.thumbnailURL { thumbnailURL = t.absoluteString }
            if let s = d.section, !s.isEmpty { section = s }
            if let b = d.byline, !b.isEmpty { byline = b }
        case .feed:
            if title.isEmpty { title = d.title }
            if standfirst.isEmpty { standfirst = d.standfirst }
            if thumbnailURL == nil { thumbnailURL = d.thumbnailURL?.absoluteString }
            if section?.isEmpty ?? true { section = d.section }
            if byline?.isEmpty ?? true { byline = d.byline }
            if d.publication == .newYorker { isHiddenByDefault = d.isHiddenByDefault }
        }
        // Bodies are only ever filled, never nilled.
        if let g = d.guardianBodyHTML, !g.isEmpty { guardianBodyHTML = g }
        if let a = d.araBodyHTML, !a.isEmpty { araBodyHTML = a }
        if let w = d.wordCount, w > 0, wordCount == nil || policy == .api { wordCount = w }
    }
}
