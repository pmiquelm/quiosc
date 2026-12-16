import SwiftUI
import UIKit
import WebKit

/// Measures one story while its screen is open: how far down the article the
/// owner has read, in words, and how long they spent. Writes to `ReadingLog`.
///
/// Words read are counted on the article only. A typeset page (the Guardian
/// and Ara reader, or the Reader view) is our own document, where the story
/// is the `<article>` element; the title, the footer and nothing else count.
/// The publisher's page, with Reader off, has menus, comments and "more
/// stories" after the end, so its scroll position alone means little: the
/// paragraphs of the Reader copy (made silently) are found on the live page,
/// and only those count. A paragraph counts as read once it has been on screen
/// (in part, its share).
///
/// Honest numbers rather than generous ones:
/// - Time counts only with the story on screen and the app in front.
/// - Without a scroll for `idleAfter`, the owner has put the phone down; time stops.
/// - Flicking to the end is not reading it: words read rise at most
///   `maxWordsPerSecond`, so a skim counts as what could have been read in that time.
@MainActor
final class ReadingTracker: ObservableObject {
    enum Source {
        case none
        /// A page with nothing Quiosc can count (a paywall teaser): time only.
        case page(WebViewHandle)
        /// Our own typeset document, with the story in `<article>`.
        case document(WebViewHandle)
        /// The publisher's page, with the Reader copy of the story it shows.
        case live(WebViewHandle, ReaderExtractor.Page)

        var handle: WebViewHandle? {
            switch self {
            case .none: nil
            case .page(let h), .document(let h), .live(let h, _): h
            }
        }
    }

    static let tick: Duration = .seconds(2)
    nonisolated static let idleAfter: TimeInterval = 120
    /// About four times a fast reader.
    nonisolated static let maxWordsPerSecond = 15.0
    /// Owner request 2026-11-30: a story read this far is saved, so it can
    /// be found again. Only when crossing the mark, so unsaving it sticks.
    nonisolated static let autoSaveShare = 0.1

    private let article: Article
    private let url: String
    private let publication: PublicationID?
    private let title: String
    private var source: Source = .none
    private var loop: Task<Void, Never>?
    private var lastTick: Date?
    private var lastScrollY: Double?
    private var lastMoved = Date()
    /// Words credited so far, including earlier visits.
    private var credited: Double = 0

    init(article: Article) {
        self.article = article
        url = article.canonicalURL
        publication = article.publication
        title = article.title
    }

    func show(_ source: Source) {
        self.source = source
    }

    /// The story screen is on top.
    func resume() {
        ReadingLog.shared.begin(url: url, publication: publication, title: title)
        credited = Double(ReadingLog.shared.entry(for: url)?.wordsRead ?? 0)
        lastTick = Date()
        lastMoved = Date()
        lastScrollY = nil
        guard loop == nil else { return }
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tick)
                guard !Task.isCancelled else { return }
                await self?.step()
            }
        }
    }

    /// Covered (a link followed from the story) or closed.
    func pause() {
        loop?.cancel()
        loop = nil
        lastTick = nil
        ReadingLog.shared.saveNow()
    }

    private func step() async {
        let now = Date()
        let elapsed = lastTick.map { now.timeIntervalSince($0) } ?? 0
        lastTick = now
        // Locked, in the app switcher, or a call on top: not reading.
        guard UIApplication.shared.applicationState == .active else { return }
        // A long gap means the app was suspended; do not count it.
        let dt = min(elapsed, 5)

        let measured = await measure()
        if let y = source.handle?.webView?.scrollView.contentOffset.y, Double(y) != lastScrollY {
            lastScrollY = Double(y)
            lastMoved = now
        }
        let idle = now.timeIntervalSince(lastMoved) > Self.idleAfter
        let seconds = idle ? 0 : dt

        var wordsRead: Int?
        if let measured, !idle {
            let before = credited
            credited = max(credited, min(Double(measured.read), credited + Self.maxWordsPerSecond * dt))
            wordsRead = Int(credited)
            if Self.crossesAutoSave(before: before, after: credited, total: measured.total), !article.isSaved {
                article.isSaved = true
            }
        }
        // The story's own length, for its read time on the row.
        if let total = measured?.total, article.wordCount != total { article.wordCount = total }
        ReadingLog.shared.record(url: url, seconds: seconds, wordsRead: wordsRead, totalWords: measured?.total, at: now)
    }

    nonisolated static func crossesAutoSave(before: Double, after: Double, total: Int) -> Bool {
        guard total > 0 else { return false }
        let mark = Double(total) * autoSaveShare
        return before < mark && after >= mark
    }

    struct Measure: Equatable {
        var read: Int
        var total: Int
    }

    private func measure() async -> Measure? {
        switch source {
        case .none, .page:
            return nil
        case .document(let handle):
            guard let view = handle.webView else { return nil }
            return await Self.evaluate(Self.documentScript, in: view, world: .page)
        case .live(let handle, let page):
            guard let view = handle.webView else { return nil }
            return await Self.evaluate(Self.liveScript(page), in: view, world: .defaultClient)
        }
    }

    static func evaluate(_ script: String, in view: WKWebView, world: WKContentWorld) async -> Measure? {
        let result: Any? = await withCheckedContinuation { continuation in
            view.evaluateJavaScript(script, in: nil, in: world) { result in
                continuation.resume(returning: try? result.get())
            }
        }
        return measure(from: result)
    }

    nonisolated static func measure(from result: Any?) -> Measure? {
        guard let dict = result as? [String: Any],
              let read = (dict["read"] as? NSNumber)?.intValue,
              let total = (dict["total"] as? NSNumber)?.intValue,
              total > 0
        else { return nil }
        return Measure(read: min(max(read, 0), total), total: total)
    }

    // MARK: Scripts

    /// Shared by both scripts: the same definition of a word as `WordCount`,
    /// and blocks that hold text without another block inside (so a `<p>` in
    /// an `<li>` is not counted twice).
    private static let helpers = """
    var SEL = 'p,li,h1,h2,h3,h4,h5,h6,blockquote,figcaption,pre,dd,dt,td,th';
    function words(t) {
      var n = 0, parts = (t || '').split(/\\s+/);
      for (var i = 0; i < parts.length; i++) { if (/[\\p{L}\\p{N}]/u.test(parts[i])) { n++; } }
      return n;
    }
    function leaves(root) {
      var out = [], all = root.querySelectorAll(SEL);
      for (var i = 0; i < all.length; i++) { if (!all[i].querySelector(SEL)) { out.push(all[i]); } }
      return out;
    }
    function key(t) { return (t || '').replace(/\\s+/g, ' ').trim().slice(0, 80); }
    function seen(el, bottom) {
      var r = el.getBoundingClientRect();
      if (r.height <= 0) { return -1; }
      if (r.bottom <= bottom) { return 1; }
      if (r.top >= bottom) { return 0; }
      return (bottom - r.top) / r.height;
    }
    """

    /// Our own page: everything in `<article>`, nothing else.
    ///
    /// Runs every `tick` while the story is open, in the page, on the thread
    /// WebKit also paints with; scanning and counting the whole story each
    /// time made long stories stutter as they scrolled. The paragraphs and
    /// their word counts are found once and kept on the page; after that a
    /// tick only asks where paragraphs are, and finds the first one below the
    /// screen by halving (they are in reading order), so it looks at a dozen
    /// paragraphs, not all of them.
    static let documentScript = """
    (function () {
      \(helpers)
      var root = document.querySelector('article');
      if (!root) { return null; }
      var st = window.__quioscDocument;
      if (!st || st.root !== root) {
        // `before[i]`: words in the shown paragraphs ahead of paragraph i.
        // A hidden paragraph (no box) counts in the total but is never read.
        var list = [], before = [0], total = 0, blocks = leaves(root);
        for (var i = 0; i < blocks.length; i++) {
          var w = words(blocks[i].textContent);
          if (!w) { continue; }
          total += w;
          if (!blocks[i].getClientRects().length) { continue; }
          list.push({ el: blocks[i], words: w });
          before.push(before[before.length - 1] + w);
        }
        st = window.__quioscDocument = { root: root, list: list, before: before, total: total };
      }
      var bottom = window.innerHeight, list = st.list;
      // The first paragraph whose bottom is below the screen; all before it are read.
      var lo = 0, hi = list.length;
      while (lo < hi) {
        var mid = (lo + hi) >> 1;
        if (list[mid].el.getBoundingClientRect().bottom <= bottom) { lo = mid + 1; } else { hi = mid; }
      }
      var read = st.before[lo];
      // Paragraphs cut by the bottom of the screen count in part.
      for (var i = lo; i < list.length; i++) {
        var s = seen(list[i].el, bottom);
        if (s === 0) { break; }
        if (s > 0) { read += list[i].words * s; }
      }
      return { read: Math.floor(read), total: st.total };
    })()
    """

    /// The publisher's page: the paragraphs of the Reader copy, found on the
    /// live page by their opening text. A paragraph the page does not have in
    /// that form (rewritten by the copy, or loaded late) takes the state of
    /// the one before it. Runs in Quiosc's own content world, so the page's
    /// scripts cannot see it; the paragraph list is kept there between runs.
    static func liveScript(_ page: ReaderExtractor.Page) -> String {
        let html = jsonString(page.bodyHTML)
        let id = jsonString(page.id.uuidString)
        return """
        (function () {
          \(helpers)
          var st = window.__quioscReading;
          if (!st || st.id !== \(id)) {
            var doc = new DOMParser().parseFromString(\(html), 'text/html');
            var list = [], total = 0, blocks = leaves(doc.body);
            for (var i = 0; i < blocks.length; i++) {
              var w = words(blocks[i].textContent);
              if (w) { list.push({ key: key(blocks[i].textContent), words: w, el: null }); total += w; }
            }
            st = window.__quioscReading = { id: \(id), list: list, total: total };
          }
          var missing = false;
          for (var i = 0; i < st.list.length; i++) {
            if (!st.list[i].el || !st.list[i].el.isConnected) { st.list[i].el = null; missing = true; }
          }
          // Looking for the missing ones scans the whole page, which most
          // pages never stop being (a paragraph the copy rewrote): every few
          // seconds at most, not every tick.
          var now = Date.now();
          if (missing && !(st.scannedAt > now - 10000)) {
            st.scannedAt = now;
            var byKey = {}, live = leaves(document.body);
            for (var j = 0; j < live.length; j++) {
              var k = key(live[j].textContent);
              if (k && !(k in byKey)) { byKey[k] = live[j]; }
            }
            for (var i = 0; i < st.list.length; i++) {
              if (!st.list[i].el && byKey[st.list[i].key]) { st.list[i].el = byKey[st.list[i].key]; }
            }
          }
          var bottom = window.innerHeight, read = 0, found = 0, prev = 0;
          for (var i = 0; i < st.list.length; i++) {
            var p = st.list[i], s = p.el ? seen(p.el, bottom) : -1;
            if (s < 0) { s = prev; } else { found += p.words; prev = s >= 1 ? 1 : 0; }
            read += p.words * s;
          }
          // Almost nothing found: the page is laid out differently from the copy.
          if (found < st.total * 0.3) { return null; }
          return { read: Math.floor(read), total: st.total };
        })()
        """
    }

    /// A JavaScript string literal (JSON is a subset), with the two line
    /// separators JSON allows but older JavaScript does not.
    nonisolated static func jsonString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed])) ?? Data("[\"\"]".utf8)
        var json = String(decoding: data, as: UTF8.self)
        json = String(json.dropFirst().dropLast())
        return json.replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
