import Foundation
import SwiftData
import os
import UIKit

/// Runs every enabled source in parallel, isolated: one dead feed records
/// `lastError` on its `FeedSource` and leaves its old rows on screen.
/// The lists never wait on this — they read SwiftData through `@Query`.
@MainActor
final class RefreshCoordinator: ObservableObject {
    /// For the background task, which has no SwiftUI environment.
    /// Strong, for the same reason as `ArchivePrefetcher.current`.
    static private(set) var current: RefreshCoordinator?

    static let foregroundStaleness: TimeInterval = 5 * 60
    static let retentionDays = 14
    /// Owner rule 2026-12-19: each paper keeps its newest stories this many,
    /// however old, so a paper that posts once a week (Construction Physics,
    /// claude.dev) never has an empty page. Older than that: `retentionDays`.
    static let keepNewestPerPaper = 10

    @Published private(set) var isRefreshing = false
    @Published private(set) var lastAttemptAt: Date?

    /// Runs after each full refresh without holding the pull-to-refresh
    /// spinner. The app sets it to start the top-stories prefetch.
    var onRefreshFinished: (@MainActor () async -> Void)?

    let container: ModelContainer
    private let session: URLSession

    init(container: ModelContainer, session: URLSession = QuioscHTTP.makeSession()) {
        self.container = container
        self.session = session
        Self.current = self
    }

    private var context: ModelContext { container.mainContext }

    /// On foreground: refresh if the last full attempt was over 5 minutes ago.
    func refreshIfStale() async {
        if let last = lastAttemptAt, Date().timeIntervalSince(last) < Self.foregroundStaleness { return }
        await refreshAll()
    }

    /// Pull to refresh, and the background tasks. The overnight task runs the
    /// prefetch itself (`thenPrefetch: false`), so it knows when it is done.
    func refreshAll(thenPrefetch: Bool = true) async {
        do {
            try FeedCatalog.seed(into: context)
        } catch {
            Logger.refresh.error("seed failed: \(String(describing: type(of: error)), privacy: .public)")
        }
        await refresh(using: makeSources())
        if thenPrefetch, let hook = onRefreshFinished {
            Task { await hook() }
        }
    }

    func makeSources() -> [any ArticleSource] {
        let descriptor = FetchDescriptor<FeedSource>(
            predicate: #Predicate { $0.enabled == true },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        let feeds = (try? context.fetch(descriptor)) ?? []
        var sources: [any ArticleSource] = feeds.compactMap { feed in
            guard let publication = feed.publication, let url = URL(string: feed.url) else { return nil }
            return RSSArticleSource(id: feed.url, publication: publication, feedURL: url, chip: feed.chip, session: session)
        }
        // Keyed adapters are added only when the key exists. RSS for that paper still runs.
        if let key = APIKeys.nyt {
            sources.append(NYTTopStoriesSource(apiKey: key, session: session))
        }
        if let key = APIKeys.guardian {
            let sections = FeedCatalog.guardianSectionIDs(from: feeds)
            if !sections.isEmpty {
                sources.append(GuardianAPISource(apiKey: key, sectionIDs: sections, session: session))
            }
        }
        return sources
    }

    func refresh(using sources: [any ArticleSource]) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastAttemptAt = Date()
        // If the owner leaves the app mid-refresh, ask iOS for the few seconds
        // needed to finish the downloads and the save instead of freezing mid-write.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Refresh")
        defer {
            isRefreshing = false
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
        let started = ContinuousClock.now
        let before = (try? context.fetchCount(FetchDescriptor<Article>())) ?? 0
        var ok = 0
        var failures: [String] = []

        await withTaskGroup(of: SourceResult.self) { group in
            for source in sources {
                group.addTask {
                    do {
                        let drafts = try await source.fetch(since: nil)
                        return SourceResult(sourceID: source.id, policy: source.mergePolicy, drafts: drafts, errorDescription: nil)
                    } catch {
                        return SourceResult(sourceID: source.id, policy: source.mergePolicy, drafts: [], errorDescription: Self.describe(error))
                    }
                }
            }
            // Kept until every source has answered (each has a 10-second
            // timeout), then written in one go, so the lists update once.
            // Written as each one answered, the list changed several times
            // over the first seconds after the app came back to the front.
            var results: [SourceResult] = []
            for await result in group { results.append(result) }
            for result in results {
                persist(result)
                if let message = result.errorDescription {
                    let name = URL(string: result.sourceID).flatMap { $0.host == nil ? nil : Diagnostics.short($0) } ?? result.sourceID
                    failures.append("\(name): \(message)")
                } else {
                    ok += 1
                }
            }
        }
        let after = (try? context.fetchCount(FetchDescriptor<Article>())) ?? 0
        Diagnostics.shared.log(.refresh, "\(ok) of \(sources.count) sources ok, \(max(0, after - before)) new stories, \(Diagnostics.seconds(since: started))"
            + (failures.isEmpty ? "" : ". Failed: " + failures.sorted().joined(separator: "; ")))
        prune()
    }

    nonisolated static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: type(of: error))
    }

    // MARK: Persist

    /// Upsert by canonical URL. A throw here is caught per result and never
    /// cancels the other sources.
    func persist(_ result: SourceResult, now: Date = Date()) {
        let feed = feedSource(url: result.sourceID)

        if let message = result.errorDescription {
            if let feed, feed.lastError != message { feed.lastError = message }
            Logger.refresh.error("source \(result.sourceID, privacy: .public) failed: \(message, privacy: .public)")
            saveIfChanged()
            return
        }

        do {
            let keys = result.drafts.map { $0.canonicalURL.absoluteString }
            let existing = try context.fetch(FetchDescriptor<Article>(predicate: #Predicate { keys.contains($0.canonicalURL) }))
            var byURL = Dictionary(existing.map { ($0.canonicalURL, $0) }, uniquingKeysWith: { first, _ in first })
            let cutoff = Self.retentionCutoff(now: now)
            // A feed's newest few go in whatever their age (`keepNewestPerPaper`);
            // the prune then trims each paper to its newest across all its feeds.
            let newest = Set(result.drafts.sorted { $0.publishedAt > $1.publishedAt }
                .prefix(Self.keepNewestPerPaper).map { $0.canonicalURL.absoluteString })

            for draft in result.drafts {
                let key = draft.canonicalURL.absoluteString
                if let article = byURL[key] {
                    article.merge(draft, policy: result.policy)
                } else {
                    // Some feeds carry years of backlog (Economist sections: 300 items).
                    // Nothing older than the retention window is inserted,
                    // except the feed's newest few.
                    guard draft.publishedAt >= cutoff || newest.contains(key) else { continue }
                    let article = Article(draft: draft, sourceID: result.sourceID, fetchedAt: now)
                    context.insert(article)
                    byURL[key] = article
                }
            }
            feed?.lastSuccessAt = now
            if feed?.lastError != nil { feed?.lastError = nil }
            if context.hasChanges { try context.save() }
        } catch {
            context.rollback()
            feed?.lastError = "Could not save: \(Self.describe(error))"
            try? context.save()
            Logger.refresh.error("persist \(result.sourceID, privacy: .public) failed")
        }
    }

    /// A save redraws every list, so skip it when nothing changed.
    private func saveIfChanged() {
        if context.hasChanges { try? context.save() }
    }

    private func feedSource(url: String) -> FeedSource? {
        var d = FetchDescriptor<FeedSource>(predicate: #Predicate { $0.url == url })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    // MARK: Prune

    static func retentionCutoff(now: Date = Date()) -> Date {
        Calendar.current.date(byAdding: .day, value: -retentionDays, to: now) ?? now
    }

    /// On launch and after each refresh. Saved rows stay until unsaved, and
    /// each paper's newest `keepNewestPerPaper` stay whatever their age.
    func prune(now: Date = Date()) {
        let cutoff = Self.retentionCutoff(now: now)
        do {
            let old = try context.fetch(FetchDescriptor<Article>(predicate: #Predicate<Article> {
                !$0.isSaved && $0.publishedAt < cutoff
            }))
            // Most runs have nothing to prune; a save would still redraw every list.
            guard !old.isEmpty else { return }
            let kept = try newestPerPaper()
            let doomed = old.filter { !kept.contains($0.canonicalURL) }
            guard !doomed.isEmpty else { return }
            for article in doomed {
                // Archives go with their rows.
                if let path = article.archivePath { ArticleArchive.remove(relativePath: path) }
                context.delete(article)
            }
            try context.save()
        } catch {
            Logger.refresh.error("prune failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    /// The canonical URLs of each paper's newest stories, saved or not.
    private func newestPerPaper() throws -> Set<String> {
        var urls = Set<String>()
        for publication in PublicationID.allCases {
            let raw = publication.rawValue
            var d = FetchDescriptor<Article>(predicate: #Predicate { $0.publicationRaw == raw }, sortBy: Article.newestFirst)
            d.fetchLimit = Self.keepNewestPerPaper
            urls.formUnion(try context.fetch(d).map(\.canonicalURL))
        }
        return urls
    }
}
