import Foundation

/// RSS item → draft. This is the copyright boundary in code: what is kept
/// and what is thrown away, per publication.
enum RSSMapper {
    static func drafts(
        from items: [RawFeedItem],
        publication: PublicationID,
        feedURL: URL,
        chip: String?,
        fetchedAt: Date = Date()
    ) -> [ArticleDraft] {
        items.compactMap { draft(from: $0, publication: publication, feedURL: feedURL, chip: chip, fetchedAt: fetchedAt) }
    }

    static func draft(
        from item: RawFeedItem,
        publication: PublicationID,
        feedURL: URL,
        chip: String?,
        fetchedAt: Date
    ) -> ArticleDraft? {
        let title = HTMLText.plainText(fromHTML: item.title)
        guard !title.isEmpty, let url = articleURL(for: item) else { return nil }

        let publishedAt = FeedDate.parse(item.pubDate) ?? FeedDate.parse(item.dcDate) ?? fetchedAt
        let plainDescription = HTMLText.plainText(fromHTML: item.descriptionHTML)

        let standfirst: String
        var araBody: String?
        switch publication {
        case .ara:
            // Ara puts the article HTML in its own `description`: the
            // publisher's syndication, so it is stored, sanitized.
            let subtitle = HTMLText.plainText(fromHTML: item.subtitle)
            standfirst = subtitle.isEmpty ? Standfirst.firstSentence(of: plainDescription) : Standfirst.cap(subtitle)
            araBody = HTMLSanitizer.sanitize(item.descriptionHTML)
        default:
            // Everyone else: a capped, tag-stripped excerpt. The rest of the
            // HTML description is dropped.
            standfirst = Standfirst.cap(dropContinueReading(plainDescription))
        }

        let section: String?
        if let chip {
            section = chip
        } else if publication == .newYorker, let first = item.categories.first {
            // "Culture / Infinite Scroll" → "Infinite Scroll"
            section = short(first.components(separatedBy: " / ").last ?? first, max: 60)
        } else if publication == .claudeDev, let first = item.categories.first {
            section = short(first, max: 60)
        } else {
            section = nil
        }

        return ArticleDraft(
            canonicalURL: canonicalArticleURL(url),
            publication: publication,
            title: title,
            standfirst: standfirst,
            publishedAt: publishedAt,
            section: section,
            byline: short(HTMLText.plainText(fromHTML: item.creator), max: 80),
            thumbnailURL: thumbnail(for: item),
            guardianBodyHTML: nil,
            araBodyHTML: araBody,
            feedURL: feedURL,
            isHiddenByDefault: publication == .newYorker && NewYorkerFilter.isHidden(title: title, categories: item.categories),
            wordCount: araBody.flatMap(Self.fullTextWords)
        )
    }

    /// `link`, not the guid (the New Yorker's guid is opaque, the Economist's
    /// is a UUID). The guid is used only when it is a permalink URL.
    /// Ara's text counts only when it is the whole article (see `Article.nativeBodyHTML`).
    static func fullTextWords(_ html: String) -> Int? {
        let text = HTMLText.plainText(fromHTML: html)
        guard text.count >= Article.araFullTextMinimum else { return nil }
        return WordCount.count(text)
    }

    static func articleURL(for item: RawFeedItem) -> URL? {
        for candidate in [item.link, item.guidIsPermaLink ? item.guid : ""] {
            guard var parts = URLComponents(string: candidate.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  parts.host != nil else { continue }
            // All five publishers serve https; ATS would block http in the web view.
            parts.scheme = "https"
            if let url = parts.url { return url }
        }
        return nil
    }

    /// One thumbnail URL: the widest image `media:content`, else `media:thumbnail`.
    static func thumbnail(for item: RawFeedItem) -> URL? {
        let images = item.media.filter { ref in
            (ref.medium == nil || ref.medium == "image") && (ref.type.map { $0.hasPrefix("image") } ?? true)
        }
        let candidates = images.sorted { $0.width > $1.width }.map(\.url) + [item.thumbnail].compactMap { $0 }
        for raw in candidates {
            if let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https" {
                return url
            }
        }
        return nil
    }

    /// Guardian RSS descriptions end in a "Continue reading..." link. It is
    /// not part of the standfirst, and it is never followed.
    static func dropContinueReading(_ text: String) -> String {
        guard let r = text.range(of: "Continue reading", options: [.backwards, .caseInsensitive]),
              text.distance(from: r.lowerBound, to: text.endIndex) <= 24 else { return text }
        return String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func short(_ s: String, max: Int) -> String? {
        let t = HTMLText.collapseWhitespace(s)
        return t.isEmpty || t.count > max ? nil : t
    }
}

/// The New Yorker stays on /feed/everything; the fix for the mix is this filter.
/// Case-insensitive substring match. "Goings On" (event listings) was added
/// after the 2026-11-02 re-GET of the feed.
enum NewYorkerFilter {
    static let hiddenCategorySubstrings = ["Podcast", "Cartoon", "Humor", "The New Yorker Festival", "Video Dept.", "Goings On"]
    static let hiddenCategoryOrTitleSubstrings = ["Gift Guide"]

    static func isHidden(title: String, categories: [String]) -> Bool {
        func matches(_ text: String, _ needles: [String]) -> Bool {
            needles.contains { text.range(of: $0, options: .caseInsensitive) != nil }
        }
        if categories.contains(where: { matches($0, hiddenCategorySubstrings + hiddenCategoryOrTitleSubstrings) }) {
            return true
        }
        return matches(title, hiddenCategoryOrTitleSubstrings)
    }
}
