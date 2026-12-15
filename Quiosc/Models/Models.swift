import Foundation
import SwiftData

/// v1 is one VersionedSchema. Before the owner depends on the store, deleting
/// it is allowed; after that, add a new schema version.
enum QuioscSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Article.self, FeedSource.self] }

    @Model
    final class Article {
        @Attribute(.unique) var canonicalURL: String
        var publicationRaw: String
        var title: String
        var standfirst: String
        var publishedAt: Date
        var section: String?
        var byline: String?
        var thumbnailURL: String?
        /// Sanitized Guardian Open Platform `body` HTML. Nil for RSS and for every other paper. Never `bodyText`.
        var guardianBodyHTML: String?
        /// Sanitized HTML from Ara’s RSS description. Nil for every other paper.
        var araBodyHTML: String?
        /// Relative path of a web archive for a paywalled page. Nil until prefetch exists.
        var archivePath: String?
        var isRead: Bool
        var isSaved: Bool
        /// New Yorker hide list (podcasts, cartoons, humor, ...). Hidden from Today;
        /// the New Yorker paper view can show them with a toggle.
        var isHiddenByDefault: Bool
        var fetchedAt: Date
        var sourceID: String
        /// Resume mid-story, native reader (or, for a web story, its Reader
        /// view): index of the paragraph at the top of the screen.
        /// Optional so an existing store migrates without a new schema version.
        var readingParagraph: Int?
        /// Resume mid-story, web page or web archive: how far down, 0 to 1.
        var readingFraction: Double?
        /// Words in the article itself: Guardian API, Ara's feed text, the
        /// page's own schema.org count, or counted once it has been on screen.
        /// Optional, so the store migrates without a new schema version.
        var wordCount: Int?
        /// The paper's own read time, when its page states one.
        var publisherMinutes: Int?

        init(draft: ArticleDraft, sourceID: String, fetchedAt: Date) {
            canonicalURL = draft.canonicalURL.absoluteString
            publicationRaw = draft.publication.rawValue
            title = draft.title
            standfirst = draft.standfirst
            publishedAt = draft.publishedAt
            section = draft.section
            byline = draft.byline
            thumbnailURL = draft.thumbnailURL?.absoluteString
            guardianBodyHTML = draft.guardianBodyHTML
            araBodyHTML = draft.araBodyHTML
            archivePath = nil
            isRead = false
            isSaved = false
            isHiddenByDefault = draft.isHiddenByDefault
            self.fetchedAt = fetchedAt
            self.sourceID = sourceID
            wordCount = draft.wordCount
        }
    }

    @Model
    final class FeedSource {
        @Attribute(.unique) var url: String
        var publicationRaw: String
        var sectionName: String
        /// Section chip shown on rows from this feed. Nil for front-page feeds.
        var chip: String?
        var enabled: Bool
        var sortOrder: Int
        var lastSuccessAt: Date?
        var lastError: String?

        init(url: String, publicationRaw: String, sectionName: String, chip: String?, enabled: Bool, sortOrder: Int) {
            self.url = url
            self.publicationRaw = publicationRaw
            self.sectionName = sectionName
            self.chip = chip
            self.enabled = enabled
            self.sortOrder = sortOrder
        }
    }
}

typealias Article = QuioscSchemaV1.Article
typealias FeedSource = QuioscSchemaV1.FeedSource

extension Article {
    /// List order everywhere: newest published first, tie-break on URL.
    /// Explicitly typed so `@Query` call sites stay cheap to type-check.
    static let newestFirst: [SortDescriptor<Article>] = [
        SortDescriptor(\Article.publishedAt, order: .reverse),
        SortDescriptor(\Article.canonicalURL),
    ]

    var publication: PublicationID? { PublicationID(rawValue: publicationRaw) }
    var url: URL? { URL(string: canonicalURL) }

    /// Ara's feed carries the whole article for some stories and only the
    /// opening paragraphs for others. Below this much text it is an excerpt,
    /// and the story opens as ara.cat's own page instead.
    static let araFullTextMinimum = 1500

    /// The stored body the native reader may show: Guardian API, or Ara RSS
    /// when it is the whole article.
    ///
    /// Asked for on every redraw of a story and for every row the offline
    /// queue looks at, so the answer for each body is remembered: working it
    /// out strips the whole article's HTML.
    var nativeBodyHTML: String? {
        if let g = guardianBodyHTML, BodyCheck.passes(g, key: "g" + canonicalURL, { HTMLSanitizer.hasReadableText($0) }) { return g }
        if let a = araBodyHTML,
           // Plain text is never longer than its HTML, so a short body needs no stripping.
           a.utf8.count >= Self.araFullTextMinimum,
           BodyCheck.passes(a, key: "a" + canonicalURL, { HTMLText.plainText(fromHTML: $0).count >= Self.araFullTextMinimum }) {
            return a
        }
        return nil
    }
}

/// Remembers `nativeBodyHTML`'s answer per body. Keyed by story and kind,
/// checked against the body's length, so a body that changes is looked at again.
private enum BodyCheck {
    private static let lock = NSLock()
    private static var answers: [String: (length: Int, passes: Bool)] = [:]

    static func passes(_ html: String, key: String, _ test: (String) -> Bool) -> Bool {
        let length = html.utf8.count
        lock.lock()
        let known = answers[key]
        lock.unlock()
        if let known, known.length == length { return known.passes }
        let result = test(html)
        lock.lock()
        answers[key] = (length, result)
        lock.unlock()
        return result
    }
}

extension FeedSource {
    var publication: PublicationID? { PublicationID(rawValue: publicationRaw) }
}

enum QuioscStore {
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: QuioscSchemaV1.self)
        if inMemory {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [config])
        }
        let config = ModelConfiguration(schema: schema, url: storeURL())
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// The store lives in the app's own Application Support, not the App Group.
    ///
    /// SwiftData's default puts it in the App Group when the app has one. iOS
    /// kills an app (0xdead10cc) that is suspended while holding a lock on a
    /// file in a shared container, and SQLite holds one while it writes: a
    /// refresh saving as the owner left the app was killed that way
    /// (TestFlight crash, 2026-12-15). The extensions never open the store.
    static func storeURL() -> URL {
        let fm = FileManager.default
        let support = URL.applicationSupportDirectory
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        let url = support.appending(path: "default.store")
        guard !fm.fileExists(atPath: url.path), let group = oldGroupStore() else { return url }
        // One-time move of the old store, with its WAL and shared-memory files,
        // before anything opens it. Saved stories and paper settings come along.
        do {
            for suffix in ["", "-wal", "-shm"] {
                let from = URL(filePath: group.path + suffix)
                guard fm.fileExists(atPath: from.path) else { continue }
                try fm.moveItem(at: from, to: URL(filePath: url.path + suffix))
            }
            Diagnostics.shared.log(.app, "database moved out of the shared App Group folder")
            return url
        } catch {
            // Put back what moved, and keep using the old place rather than start empty.
            for suffix in ["", "-wal", "-shm"] {
                let to = URL(filePath: group.path + suffix)
                let from = URL(filePath: url.path + suffix)
                if fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) {
                    try? fm.moveItem(at: from, to: to)
                }
            }
            Diagnostics.shared.log(.app, "database could not be moved: \(error.localizedDescription)")
            return group
        }
    }

    /// Where SwiftData put the store by default: the App Group's
    /// Library/Application Support. Searched for if it is not there.
    private static func oldGroupStore() -> URL? {
        let fm = FileManager.default
        guard let root = fm.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id) else { return nil }
        let usual = root.appending(path: "Library/Application Support/default.store")
        if fm.fileExists(atPath: usual.path) { return usual }
        let files = fm.enumerator(at: root, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            if file.lastPathComponent == "default.store" { return file }
        }
        return nil
    }
}
