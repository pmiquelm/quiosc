import CryptoKit
import Foundation
import Network
import SwiftData
import UIKit
import WebKit
import os

/// Settings for the top-stories prefetch. They live in Limits (DESIGN.md
/// "Offline and prefetch"): on by default, the top N = 10 of each paper
/// (owner request 2026-11-30; was 15 down Today overall), Wi-Fi only unless
/// the owner allows cellular.
enum PrefetchSettings {
    static let enabledKey = "prefetch.enabled"
    /// A new key: the old "prefetch.count" meant stories overall.
    static let countKey = "prefetch.countPerPaper"
    static let cellularKey = "prefetch.allowCellular"
    /// Owner request 2026-12-01: every saved (read later) story is kept on
    /// the phone too, whatever its age or place in the list. On by default.
    static let keepSavedKey = "prefetch.keepSaved"

    static var keepSaved: Bool {
        UserDefaults.standard.object(forKey: keepSavedKey) as? Bool ?? true
    }

    static let defaultCount = 10
    static let countRange = 5...20

    /// The top `perPaper` of each paper, in list order within a paper, taken
    /// in turns (every paper's first, then every paper's second, ...), so a
    /// run cut short by leaving Wi-Fi still covers each paper's lead stories.
    static func topPerPaper<T>(_ items: [T], perPaper: Int, paper: (T) -> PublicationID?) -> [T] {
        var byPaper: [PublicationID: [T]] = [:]
        for item in items {
            guard let p = paper(item), byPaper[p, default: []].count < perPaper else { continue }
            byPaper[p, default: []].append(item)
        }
        let lists = PublicationID.papersOrder.compactMap { byPaper[$0] }
        var out: [T] = []
        for rank in 0..<perPaper {
            for list in lists where rank < list.count { out.append(list[rank]) }
        }
        return out
    }

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var count: Int {
        let stored = UserDefaults.standard.object(forKey: countKey) as? Int ?? defaultCount
        return min(max(stored, countRange.lowerBound), countRange.upperBound)
    }

    static var allowCellular: Bool {
        UserDefaults.standard.bool(forKey: cellularKey)
    }

    // MARK: Sites the owner has opened

    /// A site is prefetched only after the owner has opened one of its stories
    /// live in Quiosc: that is where they answer its cookie question and log
    /// in. Before that, a saved copy would freeze the banner (or a paywall) in.
    static let readySitesKey = "prefetch.readySites"

    /// "www.nytimes.com" and "nytimes.com" are the same site.
    static func siteKey(_ url: URL) -> String? {
        guard var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    static var readySites: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: readySitesKey) ?? [])
    }

    /// True when the site was not ready before.
    @discardableResult
    static func markReady(_ site: String) -> Bool {
        var sites = readySites
        guard sites.insert(site).inserted else { return false }
        UserDefaults.standard.set(Array(sites).sorted(), forKey: readySitesKey)
        return true
    }

    /// Bumped when old archives must be thrown away. v2: build 4's archives
    /// were taken before the cookie banner was answered. v3: archives saved
    /// before the ad blocker still carry ads. v4: copies saved before the
    /// readable-article check may be blank (white page on 2026-12-01).
    static let archiveVersionKey = "prefetch.archiveVersion"
    static let archiveVersion = 4
}

/// On-disk web archives of logged-in publisher pages. The bytes live in
/// `Caches/archives/<sha256(canonical URL)>.webarchive`, never in SwiftData;
/// `Article.archivePath` holds the relative path. Nothing parses an archive
/// back into a body column.
enum ArticleArchive {
    static let folder = "archives"
    static let mimeType = "application/x-webarchive"

    private static var cachesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    /// Copies of pages the owner shared to Quiosc. In Application Support,
    /// not Caches: iOS never purges them, and turning offline saving off or
    /// a new archive version leaves them alone. Deleted with their story.
    static let keptFolder = "kept"

    static func relativePath(for canonicalURL: String, kept: Bool = false) -> String {
        let digest = SHA256.hash(data: Data(canonicalURL.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(kept ? keptFolder : folder)/\(hex).webarchive"
    }

    static func relativePath(for article: Article) -> String {
        relativePath(for: article.canonicalURL, kept: article.publication == .adHoc)
    }

    static func isKept(_ relativePath: String) -> Bool {
        relativePath.hasPrefix(keptFolder + "/")
    }

    static func fileURL(relativePath: String) -> URL {
        if isKept(relativePath) {
            return URL.applicationSupportDirectory.appendingPathComponent(relativePath)
        }
        return cachesDirectory.appendingPathComponent(relativePath)
    }

    /// The archive for this row, only if it is still on disk. iOS may purge
    /// Caches at any time; a missing file just means "load it live".
    static func existingFile(for article: Article) -> URL? {
        guard let path = article.archivePath else { return nil }
        let url = fileURL(relativePath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @MainActor
    static func write(_ data: Data, for article: Article) throws {
        let relative = relativePath(for: article)
        let url = fileURL(relativePath: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        replacePath(of: article, with: relative)
    }

    /// The same, with the file written off the main thread: a saved page is
    /// often several megabytes.
    @MainActor
    static func writeInBackground(_ data: Data, for article: Article) async throws {
        let relative = relativePath(for: article)
        let url = fileURL(relativePath: relative)
        try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }.value
        replacePath(of: article, with: relative)
    }

    /// A shared page's copy moved into Quiosc's own storage (`AdHocImport`).
    @MainActor
    static func adopt(_ file: URL, for article: Article) throws {
        // Kept even for a feed story: the owner shared it to have it.
        let relative = relativePath(for: article.canonicalURL, kept: true)
        let url = fileURL(relativePath: relative)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: file, to: url)
        replacePath(of: article, with: relative)
    }

    /// A story that had a copy in the other place (a feed story shared, so
    /// now kept) loses the old file.
    @MainActor
    private static func replacePath(of article: Article, with relative: String) {
        if let old = article.archivePath, old != relative { remove(relativePath: old) }
        article.archivePath = relative
    }

    static func remove(relativePath: String) {
        try? FileManager.default.removeItem(at: fileURL(relativePath: relativePath))
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: cachesDirectory.appendingPathComponent(folder))
    }
}

/// Loads the first N Today stories that have no native body into one hidden
/// `WKWebView`, one at a time, with the reader's own cookie jar, and saves a
/// web archive of each so a tap opens instantly and offline.
///
/// Foreground only, after a refresh, Wi-Fi unless cellular is allowed.
/// Never two loads at once.
@MainActor
final class ArchivePrefetcher: NSObject, ObservableObject {
    /// Strong: the overnight task may launch the app with no screen, and the
    /// task needs this object for as long as the app runs.
    static private(set) var current: ArchivePrefetcher?

    /// A page that has not finished by then is skipped for this run.
    static let pageTimeout: Duration = .seconds(30)
    /// Let late layout and lazy images settle before archiving.
    static let settleDelay: Duration = .seconds(2)
    /// After a refresh, wait this long before starting, so the first seconds
    /// back in the app are not spent loading hidden pages.
    static let startDelay: Duration = .seconds(20)

    @Published private(set) var isRunning = false
    @Published private(set) var lastSummary: String?

    private let container: ModelContainer
    private let pathMonitor = NWPathMonitor()

    private var webView: WKWebView?
    private var pending: CheckedContinuation<Bool, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var mainFrameFailed = false
    private var rerunRequested = false
    /// Set for the overnight task, which runs with the app off screen.
    private var inBackground = false
    /// Saved copies with no story to count, so they are not tried again
    /// until the app is next launched.
    private var uncountable = Set<String>()
    /// Why the last page load failed, for Diagnostics.
    private var lastLoadProblem = ""

    init(container: ModelContainer) {
        self.container = container
        super.init()
        pathMonitor.start(queue: DispatchQueue(label: "com.miquelmir.quiosc.prefetch.path"))
        Self.current = self
        let defaults = UserDefaults.standard
        if defaults.integer(forKey: PrefetchSettings.archiveVersionKey) < PrefetchSettings.archiveVersion {
            clearAll()
            defaults.set(PrefetchSettings.archiveVersion, forKey: PrefetchSettings.archiveVersionKey)
        }
    }

    /// The owner left a live story. The first time for a site, drop any copy
    /// of that site saved before (banner and all) and prefetch it again.
    func siteWasOpened(_ url: URL) {
        guard let site = PrefetchSettings.siteKey(url), PrefetchSettings.markReady(site) else { return }
        let descriptor = FetchDescriptor<Article>(predicate: #Predicate { $0.archivePath != nil })
        for article in (try? context.fetch(descriptor)) ?? [] {
            guard let path = article.archivePath, !ArticleArchive.isKept(path),
                  article.url.flatMap(PrefetchSettings.siteKey) == site else { continue }
            ArticleArchive.remove(relativePath: path)
            article.archivePath = nil
        }
        try? context.save()
        Task { await run() }
    }

    private var context: ModelContext { container.mainContext }

    // MARK: Run

    /// `inBackground`: the overnight task, with the app off screen. It keeps
    /// every other rule (prefetch on, Wi-Fi unless cellular is allowed, sites
    /// the owner has opened) and stops when the task is cancelled.
    func run(inBackground: Bool = false) async {
        guard !isRunning else {
            rerunRequested = true
            return
        }
        self.inBackground = inBackground
        isRunning = true
        defer {
            isRunning = false
            self.inBackground = false
            webView = nil
        }

        // Needs no network, so before the Wi-Fi rule; and shared pages are
        // kept even with offline saving off.
        await countSavedCopies()

        guard PrefetchSettings.enabled else { return }
        guard canContinue() else {
            Diagnostics.shared.log(.offline, "not started\(inBackground ? " (background)" : ""): \(stopReason())")
            return
        }

        repeat {
            rerunRequested = false
            let queue = candidates(perPaper: PrefetchSettings.count)
            var saved = 0
            var failed = 0
            let ready = PrefetchSettings.readySites.sorted().joined(separator: ", ")
            Diagnostics.shared.log(.offline, "run\(inBackground ? " (background)" : ""): \(queue.count) to save, \(PrefetchSettings.count) per paper, sites opened: \(ready.isEmpty ? "none" : ready)")
            for article in queue {
                guard canContinue() else {
                    Diagnostics.shared.log(.offline, "stopped: \(stopReason())")
                    break
                }
                if await archive(article) { saved += 1 } else { failed += 1 }
            }
            let top = topWebStories(perPaper: PrefetchSettings.count)
            let onPhone = top.filter { ArticleArchive.existingFile(for: $0) != nil }.count
            let savedStories = savedWebStories()
            let savedOnPhone = savedStories.filter { ArticleArchive.existingFile(for: $0) != nil }.count
            lastSummary = PrefetchSettings.readySites.isEmpty
                ? "Open a story from each paper once to start saving its top stories."
                : "\(onPhone) of \(top.count) top stories (\(PrefetchSettings.count) per paper) are on this phone."
                    + (savedStories.isEmpty ? "" : " Saved: \(savedOnPhone) of \(savedStories.count).")
            Logger.reading.info("prefetch: saved \(saved), failed \(failed), on phone \(onPhone)")
            Diagnostics.shared.log(.offline, "done: saved \(saved), not saved \(failed), \(onPhone) of \(top.count) top stories and \(savedOnPhone) of \(savedStories.count) saved stories on the phone")
        } while rerunRequested && canContinue()
    }

    /// Turning prefetch off deletes every archive but shared pages' copies.
    func clearAll() {
        let descriptor = FetchDescriptor<Article>(predicate: #Predicate { $0.archivePath != nil })
        for article in (try? context.fetch(descriptor)) ?? [] {
            guard let path = article.archivePath, !ArticleArchive.isKept(path) else { continue }
            article.archivePath = nil
        }
        try? context.save()
        ArticleArchive.removeAll()
        lastSummary = nil
    }

    /// Saved stories first (the owner asked for those), then each paper's
    /// top stories, skipping rows whose archive is already on disk.
    func candidates(perPaper: Int) -> [Article] {
        var seen = Set<String>()
        return (savedWebStories() + topWebStories(perPaper: perPaper)).filter {
            seen.insert($0.canonicalURL).inserted && ArticleArchive.existingFile(for: $0) == nil
        }
    }

    /// Every saved story that opens as a web page on a site the owner has
    /// opened (any site, for a shared page), newest first. No age or filter limit: saving it is the choice.
    private func savedWebStories() -> [Article] {
        guard PrefetchSettings.keepSaved else { return [] }
        let ready = PrefetchSettings.readySites
        let rows = (try? context.fetch(FetchDescriptor<Article>(
            predicate: #Predicate { $0.isSaved == true },
            sortBy: Article.newestFirst
        ))) ?? []
        return rows.filter { article in
            guard article.nativeBodyHTML == nil,
                  let url = article.url, url.scheme == "https",
                  let site = PrefetchSettings.siteKey(url) else { return false }
            // A page the owner shared is wanted whole whatever the site: the
            // readable-article check still keeps out banners and login walls.
            return ready.contains(site) || article.publication == .adHoc
        }
    }

    /// Each paper's list as its Papers page shows it (newest first, its
    /// turned-on sections, muted words), counting only stories that open as a
    /// web page on a site the owner has opened, so N is not spent on stories
    /// the native reader already has or on a cookie banner.
    private func topWebStories(perPaper: Int) -> [Article] {
        let ready = PrefetchSettings.readySites
        let disabled = Set(((try? context.fetch(FetchDescriptor<FeedSource>())) ?? []).filter { !$0.enabled }.map(\.url))
        let filter = FilterSettings.current(disabledSources: disabled)
        let now = Date()
        var descriptor = FetchDescriptor<Article>(
            sortBy: Article.newestFirst
        )
        descriptor.fetchLimit = 2000
        let rows = (try? context.fetch(descriptor)) ?? []
        let eligible = rows.filter { article in
            guard filter.allows(article, in: .paper, now: now),
                  // Podcasts, cartoons and the like, unless shown in Settings.
                  !(filter.hideNewYorkerExtras && article.isHiddenByDefault),
                  article.nativeBodyHTML == nil,
                  let url = article.url, url.scheme == "https",
                  let site = PrefetchSettings.siteKey(url) else { return false }
            return ready.contains(site)
        }
        return PrefetchSettings.topPerPaper(eligible, perPaper: perPaper) { $0.publication }
    }

    /// The first rule `canContinue` fails, in words.
    private func stopReason() -> String {
        if !PrefetchSettings.enabled { return "offline saving is off" }
        if Task.isCancelled { return "background time ran out" }
        if !inBackground, UIApplication.shared.applicationState != .active { return "app not in front" }
        let path = pathMonitor.currentPath
        if path.status != .satisfied { return "no network" }
        if path.isExpensive || path.usesInterfaceType(.cellular) { return "on cellular (not allowed)" }
        return "unknown"
    }

    private func canContinue() -> Bool {
        guard PrefetchSettings.enabled else { return false }
        guard !Task.isCancelled else { return false }
        guard inBackground || UIApplication.shared.applicationState == .active else { return false }
        let path = pathMonitor.currentPath
        guard path.status == .satisfied else { return false }
        if path.isExpensive || path.usesInterfaceType(.cellular) {
            return PrefetchSettings.allowCellular
        }
        return true
    }

    // MARK: One page

    private func archive(_ article: Article) async -> Bool {
        guard let url = article.url else { return false }
        let started = ContinuousClock.now
        let name = Diagnostics.short(url)
        let view = await loader()
        lastLoadProblem = ""
        guard await load(url, in: view) else {
            Diagnostics.shared.log(.offline, "not saved \(name): \(lastLoadProblem.isEmpty ? "did not load" : lastLoadProblem) (\(Diagnostics.seconds(since: started)))")
            return false
        }
        try? await Task.sleep(for: Self.settleDelay)
        // Only a page with an article on it: not a blank page, a bot check
        // ("Just a moment…"), a login wall or a paywall teaser. The same test
        // as Reader; only its word count is kept.
        guard let page = await ReaderExtractor.extract(from: view) else {
            Logger.reading.info("prefetch: no article on the page, not saved")
            let title = (view.title ?? "").prefix(60)
            Diagnostics.shared.log(.offline, "not saved \(name): no article on the page (title \"\(title)\")")
            return false
        }
        await noteReadTime(of: article, page: page, in: view)

        let data: Data? = await withCheckedContinuation { continuation in
            view.createWebArchiveData { result in
                continuation.resume(returning: try? result.get())
            }
        }
        guard let data, !data.isEmpty else {
            Diagnostics.shared.log(.offline, "not saved \(name): WebKit made no archive")
            return false
        }
        do {
            try await ArticleArchive.writeInBackground(data, for: article)
            try context.save()
            Diagnostics.shared.log(.offline, "saved \(name), \(data.count / 1024) KB (\(Diagnostics.seconds(since: started)))")
            return true
        } catch {
            Logger.reading.error("prefetch write failed: \(String(describing: type(of: error)), privacy: .public)")
            return false
        }
    }

    /// The read time on the row: the story's own words, and the paper's
    /// figure if the page states one. Only the numbers are kept.
    private func noteReadTime(of article: Article, page: ReaderExtractor.Page, in view: WKWebView) async {
        let facts = await ReadTime.pageFacts(in: view)
        guard article.modelContext != nil else { return } // pruned meanwhile
        let words = page.wordCount
        if words > 0, article.wordCount != words { article.wordCount = words }
        if let facts { article.apply(facts) }
    }

    /// Owner report 2026-12-27: stories on the phone with no read time. Copies
    /// saved before the words were counted, and pages shared to Quiosc, are
    /// opened once from disk, off screen, to count them.
    private func countSavedCopies() async {
        let descriptor = FetchDescriptor<Article>(predicate: #Predicate {
            $0.archivePath != nil && $0.wordCount == nil && $0.publisherMinutes == nil
        })
        let waiting = ((try? context.fetch(descriptor)) ?? []).filter { !uncountable.contains($0.canonicalURL) }
        guard !waiting.isEmpty else { return }

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        if let rules = await ContentBlocker.textOnlyRuleList() { config.userContentController.add(rules) }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = self

        var counted = 0
        for article in waiting {
            guard !Task.isCancelled, inBackground || UIApplication.shared.applicationState == .active else { break }
            guard article.modelContext != nil, let url = article.url,
                  let file = ArticleArchive.existingFile(for: article) else { continue }
            let key = article.canonicalURL
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: file) }.value
            guard let data else { continue }
            let loaded = await load(in: view) {
                view.load(data, mimeType: ArticleArchive.mimeType, characterEncodingName: "utf-8", baseURL: url)
            }
            if !loaded { view.stopLoading() }
            guard loaded, let page = await ReaderExtractor.extract(from: view) else {
                // Cut short is not the copy's fault: try it again next time.
                if !Task.isCancelled { uncountable.insert(key) }
                continue
            }
            await noteReadTime(of: article, page: page, in: view)
            counted += 1
        }
        view.navigationDelegate = nil
        try? context.save()
        Diagnostics.shared.log(.offline, "read time: counted \(counted) of \(waiting.count) copies already on the phone")
    }

    private func loader() async -> WKWebView {
        if let webView { return webView }
        let config = WKWebViewConfiguration()
        await ContentBlocker.install(in: config.userContentController) // saved copies are ad-free too
        config.websiteDataStore = .default() // the reader's cookie jar, so the login is sent
        config.mediaTypesRequiringUserActionForPlayback = .all // a hidden view must never play sound
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        webView = view
        return view
    }

    private func load(_ url: URL, in view: WKWebView) async -> Bool {
        await load(in: view) { view.load(URLRequest(url: url)) }
    }

    private func load(in view: WKWebView, start: () -> Void) async -> Bool {
        mainFrameFailed = false
        return await withCheckedContinuation { continuation in
            pending = continuation
            start()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: Self.pageTimeout)
                guard !Task.isCancelled else { return }
                self?.lastLoadProblem = "timed out after \(Self.pageTimeout)"
                self?.finish(false)
            }
        }
    }

    /// A story was just saved: keep it on the phone too (if the setting is on).
    /// Runs the queue, which puts saved stories first.
    static func saveSoon() {
        guard PrefetchSettings.keepSaved, let current else { return }
        Task { await current.run() }
    }

    /// The overnight task ran out of time: give up on the page being loaded.
    func stopCurrentPage() {
        lastLoadProblem = "background time ran out"
        finish(false)
    }

    private func finish(_ ok: Bool) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let continuation = pending else { return }
        pending = nil
        if !ok { webView?.stopLoading() }
        continuation.resume(returning: ok)
    }
}

extension ArchivePrefetcher: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse,
           http.statusCode >= 400 {
            mainFrameFailed = true
            lastLoadProblem = "HTTP \(http.statusCode)"
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(!mainFrameFailed)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        self.webView = nil
        lastLoadProblem = "web page process ended"
        finish(false)
    }

    /// No pop-ups from a hidden view.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }

    private func fail(_ error: Error) {
        let ns = error as NSError
        // -999 is a cancelled load (a redirect replacing it), not a failure.
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
        lastLoadProblem = "error \(ns.domain) \(ns.code)"
        finish(false)
    }
}
