import Foundation
import os

/// Owner request 2026-11-29: a Usage tab with how many stories, and how many
/// words, were read, by time and by paper.
///
/// Stories are pruned after 14 days and `isRead` has no date, so the store
/// cannot answer that. This is a separate, small log: one entry per story,
/// written the first time it is opened, kept until the owner clears it.
/// A JSON file in Application Support (not Caches, which iOS may purge),
/// outside SwiftData so the article schema does not change.
@MainActor
final class ReadingLog: ObservableObject {
    static let shared = ReadingLog()

    struct Entry: Codable, Equatable, Sendable {
        /// The story's canonical URL: one entry per story, however often it is opened.
        var url: String
        var publicationRaw: String
        var title: String
        /// The first time it was opened in Quiosc.
        var openedAt: Date
        /// Words in the story's text, when Quiosc had the text: the stored body
        /// (Guardian, Ara), or the Reader copy of the page. Nil for a page with
        /// nothing to read (a paywall teaser, a page that did not load).
        var words: Int?

        var publication: PublicationID? { PublicationID(rawValue: publicationRaw) }
    }

    @Published private(set) var entries: [Entry] = []
    private let fileURL: URL?
    private var index: [String: Int] = [:]

    /// `fileURL: nil` keeps the log in memory only (tests).
    init(fileURL: URL? = ReadingLog.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            do {
                entries = try Self.decoder.decode([Entry].self, from: data)
            } catch {
                Logger.reading.error("reading log unreadable: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
        reindex()
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("reading-log.json")
    }

    func contains(_ url: String) -> Bool { index[url] != nil }

    func hasWords(for url: String) -> Bool {
        index[url].map { entries[$0].words != nil } ?? false
    }

    /// The first open adds the story; later opens only fill in a missing word count.
    func recordOpen(url: String, publication: PublicationID?, title: String, words: Int?, at date: Date = Date()) {
        if let i = index[url] {
            guard entries[i].words == nil, let words else { return }
            entries[i].words = words
        } else {
            entries.append(Entry(
                url: url,
                publicationRaw: publication?.rawValue ?? "",
                title: title,
                openedAt: date,
                words: words
            ))
            index[url] = entries.count - 1
        }
        save()
    }

    func recordOpen(_ article: Article, words: Int?) {
        recordOpen(url: article.canonicalURL, publication: article.publication, title: article.title, words: words)
    }

    /// A web story's word count arrives after the page has loaded.
    func recordWords(_ words: Int, for article: Article) {
        recordOpen(article, words: words)
    }

    func clear() {
        entries = []
        reindex()
        save()
    }

    private func reindex() {
        index = Dictionary(entries.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            Logger.reading.error("reading log not saved: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

enum WordCount {
    /// Runs of letters or digits separated by spaces; punctuation alone is not a word.
    static func inText(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace })
            .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
            .count
    }

    static func inHTML(_ html: String) -> Int {
        inText(HTMLText.plainText(fromHTML: html))
    }
}
