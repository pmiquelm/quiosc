import Foundation
import os

/// Owner request 2026-11-29: a Usage tab with stories, words read and time
/// spent, by time and by paper, and which stories were left unfinished.
///
/// Stories are pruned after 14 days and `isRead` has no date, so the store
/// cannot answer that. This is a separate, small log: one entry per story,
/// kept until the owner clears it. A JSON file in Application Support (not
/// Caches, which iOS may purge), outside SwiftData so the article schema
/// does not change. `ReadingTracker` writes to it while a story is on screen.
@MainActor
final class ReadingLog: ObservableObject {
    static let shared = ReadingLog()

    /// Read past this share of the words and a story is finished.
    nonisolated static let finishedShare = 0.9
    /// Unfinished and not opened again for this long: abandoned.
    nonisolated static let abandonedAfter: TimeInterval = 24 * 60 * 60

    struct Day: Codable, Equatable, Sendable {
        /// Start of the day, in the calendar the phone had then.
        var date: Date
        var wordsRead: Int
        var seconds: Double
    }

    struct Entry: Codable, Equatable, Sendable {
        /// The story's canonical URL: one entry per story, however often it is opened.
        var url: String
        var publicationRaw: String
        var title: String
        /// The first time it was opened in Quiosc.
        var openedAt: Date
        /// The last time it was on screen.
        var lastReadAt: Date
        /// Words in the article itself (not the page's furniture or what follows
        /// the story). Nil when Quiosc never had the text: a paywall teaser,
        /// a page that did not load.
        var totalWords: Int?
        /// How far down the article the owner has got, in words. Only goes up.
        var wordsRead: Int = 0
        /// Time with the story on screen and the phone in use.
        var seconds: Double = 0
        /// Words read and time, by the day they happened.
        var days: [Day] = []

        var publication: PublicationID? { PublicationID(rawValue: publicationRaw) }

        /// 0...1, nil without a word count.
        var progress: Double? {
            guard let totalWords, totalWords > 0 else { return nil }
            return min(1, Double(wordsRead) / Double(totalWords))
        }

        var isFinished: Bool { (progress ?? 0) >= ReadingLog.finishedShare }

        func isAbandoned(now: Date) -> Bool {
            progress != nil && !isFinished && now.timeIntervalSince(lastReadAt) >= ReadingLog.abandonedAfter
        }
    }

    /// Not `@Published`: the tracker writes here every couple of seconds while
    /// a story is open, and each change used to redraw every story row in
    /// every list (and the Usage charts) hidden behind the story. Observers
    /// hear about changes in `publishChanges()`: when the story is left or
    /// the app leaves the screen (`saveNow`), which is when they can be seen.
    private(set) var entries: [Entry] = []
    /// The owner's reading speed over the whole log, for read-time estimates.
    /// Nil until there is enough reading (`ReadTime.minimumSecondsForSpeed`).
    private(set) var wordsPerMinute: Double?
    private var unpublished = false
    private let fileURL: URL?
    private var index: [String: Int] = [:]
    private var saveTask: Task<Void, Never>?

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
        updateSpeed()
    }

    /// Rounded to 10 wpm, so a small change does not move every estimate.
    private func updateSpeed() {
        let wpm = ReadTime.personalWordsPerMinute(entries).map { ($0 / 10).rounded() * 10 }
        if wpm != wordsPerMinute { wordsPerMinute = wpm }
    }

    /// Tells the rows and the Usage tab about what changed since last time.
    func publishChanges() {
        guard unpublished else { return }
        unpublished = false
        objectWillChange.send()
        updateSpeed()
    }

    private func changed() {
        unpublished = true
        scheduleSave()
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("reading-log.json")
    }

    func entry(for url: String) -> Entry? { index[url].map { entries[$0] } }

    /// The first open adds the story; later opens only touch `lastReadAt`.
    func begin(url: String, publication: PublicationID?, title: String, at date: Date = Date()) {
        if let i = index[url] {
            entries[i].lastReadAt = date
        } else {
            entries.append(Entry(
                url: url,
                publicationRaw: publication?.rawValue ?? "",
                title: title,
                openedAt: date,
                lastReadAt: date
            ))
            index[url] = entries.count - 1
        }
        changed()
    }

    /// Adds time spent and moves the words-read mark forward (never back).
    /// What is gained is booked on the day of `date`.
    func record(
        url: String,
        seconds: Double,
        wordsRead: Int?,
        totalWords: Int?,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) {
        guard let i = index[url] else { return }
        var e = entries[i]
        if let totalWords, totalWords > 0 { e.totalWords = totalWords }
        var gained = 0
        if let wordsRead {
            let capped = min(wordsRead, e.totalWords ?? wordsRead)
            if capped > e.wordsRead {
                gained = capped - e.wordsRead
                e.wordsRead = capped
            }
        }
        let seconds = max(0, seconds)
        guard gained > 0 || seconds > 0 || e != entries[i] else { return }
        e.seconds += seconds
        e.lastReadAt = date
        let day = calendar.startOfDay(for: date)
        if let d = e.days.lastIndex(where: { $0.date == day }) {
            e.days[d].wordsRead += gained
            e.days[d].seconds += seconds
        } else if gained > 0 || seconds > 0 {
            e.days.append(Day(date: day, wordsRead: gained, seconds: seconds))
        }
        entries[i] = e
        changed()
    }

    func clear() {
        entries = []
        reindex()
        unpublished = true
        publishChanges()
        saveNow()
    }

    /// The tracker calls `record` every couple of seconds; the file is written
    /// at most every few seconds (without redrawing anything), and at once
    /// when the story is left or the app leaves the screen.
    private func scheduleSave() {
        guard fileURL != nil, saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.write()
        }
    }

    /// The story was left or the app is leaving the screen: write the file
    /// and let the rows show the new progress.
    func saveNow() {
        publishChanges()
        write()
    }

    private func write() {
        saveTask?.cancel()
        saveTask = nil
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            Logger.reading.error("reading log not saved: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    private func reindex() {
        index = Dictionary(entries.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // Dates as Foundation stores them (seconds since 2001, a Double), so they
    // read back exactly as they were written.
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()
}
