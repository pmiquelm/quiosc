import SafariServices
import SwiftUI
import WebKit
import os

/// The publisher's own page, inside Quiosc. `WKWebsiteDataStore.default()`
/// is this app's own cookie jar (not Safari's): the owner logs in once per
/// site and the login persists. No cookie export, no JavaScript bridge, no
/// user-agent spoof, no scraping of the page.
struct PublisherWebView: View {
    let url: URL
    /// A saved web archive of this page. Opened from disk instead of the network.
    var archiveFile: URL? = nil
    /// Called when the owner leaves a live page (not an archive) that loaded.
    /// By then they have answered the site's cookie question and logged in,
    /// so a web archive taken now does not freeze a consent banner into it.
    var onLeaveLivePage: ((WKWebView) -> Void)? = nil
    /// Resume mid-story: where the owner left this page, 0 to 1. Nil starts at the top.
    var startFraction: Double? = nil
    /// Called, debounced, while the owner scrolls the story itself (not a link
    /// followed from it), and once more on leaving.
    var onScrollFraction: ((Double) -> Void)? = nil
    /// Filled with the live web view, for Reader.
    var handle: WebViewHandle? = nil
    /// True while Reader covers this page: Quiosc's bar stays on screen (it
    /// holds the Reader button) and the site's header is put back.
    var keepsBarVisible = false
    /// True while Reader's copy covers this page: the page is hidden and its
    /// media suspended, so it stops drawing (ads, video, animations) under
    /// the copy being scrolled. Shown again, as it was, when Reader goes.
    var isCovered = false
    /// The main frame started, finished, or failed to load a page.
    var onPageStarted: (() -> Void)? = nil
    var onPageFinished: (() -> Void)? = nil
    var onPageFailed: (() -> Void)? = nil

    @State private var progress: Double = 0
    /// The page that refused to load, while it is the one on screen. Cleared
    /// when the next page starts, so the Safari-sheet button goes away again.
    @State private var failedURL: URL?
    @State private var showSafari = false
    /// Scrolling down hides Quiosc's bar and the site's own sticky header;
    /// scrolling up, or reaching the top, brings both back.
    @State private var chromeHidden = false
    /// Height of the status bar plus Quiosc's bar, measured while the bar shows.
    /// The page keeps this inset when the bar hides, so it never moves.
    @State private var barInset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            // The page runs under the bars and keeps one size: hiding a bar
            // never resizes it, so the site never re-lays out and nothing jumps.
            webView
                .ignoresSafeArea(.container, edges: .top)
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onChange(of: proxy.safeAreaInsets.top, initial: true) { _, top in
                        if !chromeHidden || keepsBarVisible { barInset = top }
                    }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .toolbar(chromeHidden && !keepsBarVisible ? .hidden : .visible, for: .navigationBar)
        // Full screen while reading: the clock and battery go with the bar.
        .statusBarHidden(chromeHidden && !keepsBarVisible)
        .overlay(alignment: .top) {
            if progress > 0, progress < 1 {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            }
        }
        .overlay(alignment: .bottom) {
            // Only when the embedded page refused to load. Not on every article.
            if failedURL != nil {
                Button {
                    showSafari = true
                } label: {
                    Label("Open in a Safari sheet", systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
                .padding(.bottom, 32)
            }
        }
        .sheet(isPresented: $showSafari) {
            SafariSheet(url: failedURL ?? url)
                .ignoresSafeArea()
        }
    }

    private var webView: some View {
        PublisherWebViewRepresentable(
            url: url,
            archiveFile: archiveFile,
            onLeaveLivePage: onLeaveLivePage,
            startFraction: startFraction,
            onScrollFraction: onScrollFraction,
            handle: handle,
            onProgress: { progress = $0 },
            onFailure: { failedURL = $0 ?? url },
            onChromeHidden: { hidden in
                // Same length and curve as the site header's slide in SiteChrome.
                withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4)) { chromeHidden = hidden }
            },
            keepsBarVisible: keepsBarVisible,
            isCovered: isCovered,
            onPageStarted: {
                failedURL = nil
                onPageStarted?()
            },
            onPageFinished: onPageFinished,
            onPageFailed: onPageFailed,
            topInset: barInset
        )
    }
}

private struct PublisherWebViewRepresentable: UIViewRepresentable {
    let url: URL
    let archiveFile: URL?
    let onLeaveLivePage: ((WKWebView) -> Void)?
    let startFraction: Double?
    let onScrollFraction: ((Double) -> Void)?
    let handle: WebViewHandle?
    let onProgress: (Double) -> Void
    /// The page that failed, when WebKit says which one.
    let onFailure: (URL?) -> Void
    let onChromeHidden: (Bool) -> Void
    let keepsBarVisible: Bool
    let isCovered: Bool
    let onPageStarted: (() -> Void)?
    let onPageFinished: (() -> Void)?
    let onPageFailed: (() -> Void)?
    /// Space under the status bar and Quiosc's bar, in points.
    let topInset: CGFloat

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(onProgress: onProgress, onFailure: onFailure, onLeaveLivePage: onLeaveLivePage)
        coordinator.onChromeHidden = onChromeHidden
        coordinator.onPageStarted = onPageStarted
        coordinator.onPageFinished = onPageFinished
        coordinator.onPageFailed = onPageFailed
        coordinator.storyURL = url
        coordinator.startFraction = startFraction
        coordinator.onScrollFraction = onScrollFraction
        return coordinator
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = SteadyWebView(frame: .zero, configuration: config)
        view.topInset = topInset
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.observe(view)
        handle?.webView = view
        let archiveData = archiveFile.flatMap { try? Data(contentsOf: $0) }
        context.coordinator.isArchive = archiveData != nil
        let url = url
        let coordinator = context.coordinator
        coordinator.archiveFile = archiveFile
        let load: () -> Void = { [weak view] in
            guard let view else { return }
            if let archiveData {
                coordinator.handle = handle
                handle?.showingSavedCopy = true
                coordinator.watchArchive(in: view)
                view.load(archiveData, mimeType: ArticleArchive.mimeType, characterEncodingName: "utf-8", baseURL: url)
            } else {
                view.load(URLRequest(url: url))
            }
        }
        // Ad rules first, so the first paint is already clean.
        let controller = view.configuration.userContentController
        controller.addUserScript(SiteChrome.userScript)
        if ContentBlocker.installIfReady(in: controller) {
            load()
        } else {
            Task { @MainActor in
                await ContentBlocker.install(in: controller)
                load()
            }
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        (view as? SteadyWebView)?.topInset = topInset
        context.coordinator.onProgress = onProgress
        context.coordinator.onFailure = onFailure
        context.coordinator.onLeaveLivePage = onLeaveLivePage
        context.coordinator.onScrollFraction = onScrollFraction
        context.coordinator.onChromeHidden = onChromeHidden
        context.coordinator.onPageStarted = onPageStarted
        context.coordinator.onPageFinished = onPageFinished
        context.coordinator.onPageFailed = onPageFailed
        if view.isHidden != isCovered {
            view.isHidden = isCovered
            view.setAllMediaPlaybackSuspended(isCovered, completionHandler: nil)
        }
        if keepsBarVisible {
            // Not during the view update: this reports back into SwiftUI state.
            let coordinator = context.coordinator
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                coordinator.showChrome(in: view)
            }
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.saveFractionNow(view)
        guard !coordinator.isArchive, coordinator.loadedOK, !coordinator.mainFrameFailed else { return }
        // Put the site's header back before the web archive is taken.
        SiteChrome.set(hidden: false, in: view)
        coordinator.onLeaveLivePage?(view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var onProgress: (Double) -> Void
        var onFailure: (URL?) -> Void
        var onLeaveLivePage: ((WKWebView) -> Void)?
        var isArchive = false
        var archiveFile: URL?
        weak var handle: WebViewHandle?
        /// The saved copy's own load is under way. Its page scripts stay off:
        /// the copy is the page as it was already drawn, and the site's
        /// scripts running again over it (offline, or on stale data) could
        /// blank it, which is the white page seen on 2026-12-01.
        private var archiveLoading = false
        /// A saved copy that shows less text than this is not the story
        /// (a blank page, a "Just a moment…" check): drop it and load live.
        static let archiveMinimumText = 200
        static let archiveTimeout: Duration = .seconds(6)
        /// The page on screen came back as an HTTP error. Reset when the next page starts.
        private(set) var mainFrameFailed = false
        /// The live page finished loading at least once without an HTTP error.
        private(set) var loadedOK = false
        private var progressObservation: NSKeyValueObservation?
        private var scrollObservation: NSKeyValueObservation?

        // Resume mid-story
        var storyURL: URL?
        var startFraction: Double?
        var onScrollFraction: ((Double) -> Void)?
        /// Off until the saved place is back on screen, so the page's own
        /// first paint at the top does not overwrite it.
        private var recording = false
        private var restoreStarted = false
        private lazy var saver = Debouncer(delay: ReadingPlace.debounce)

        // Page events, for Reader
        var onPageStarted: (() -> Void)?
        var onPageFinished: (() -> Void)?
        var onPageFailed: (() -> Void)?

        // Hide bars on scroll
        var onChromeHidden: ((Bool) -> Void)?
        private var chromeHidden = false
        private var lastOffsetY: CGFloat = 0
        /// Distance scrolled in the current direction.
        private var travel: CGFloat = 0

        init(
            onProgress: @escaping (Double) -> Void,
            onFailure: @escaping (URL?) -> Void,
            onLeaveLivePage: ((WKWebView) -> Void)?
        ) {
            self.onProgress = onProgress
            self.onFailure = onFailure
            self.onLeaveLivePage = onLeaveLivePage
        }

        func watchArchive(in view: WKWebView) {
            archiveLoading = true
            Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: Self.archiveTimeout)
                guard let self, let view, self.isArchive, self.archiveLoading else { return }
                self.abandonArchive(view, reason: "timed out")
            }
        }

        /// The saved copy is no good: delete it (the prefetcher saves a new
        /// one later) and show the live page instead.
        private func abandonArchive(_ view: WKWebView, reason: String) {
            isArchive = false
            handle?.showingSavedCopy = false
            archiveLoading = false
            if let archiveFile { try? FileManager.default.removeItem(at: archiveFile) }
            Logger.reading.info("saved copy dropped: \(reason, privacy: .public)")
            Diagnostics.shared.log(.page, "saved copy of \(Diagnostics.short(storyURL)) dropped, \(reason); loading live")
            if let storyURL { view.load(URLRequest(url: storyURL)) }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            preferences: WKWebpagePreferences,
            decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            // Quiosc's own scripts (bar hiding, resume, word count) still run.
            preferences.allowsContentJavaScript = !(isArchive && archiveLoading)
            decisionHandler(.allow, preferences)
        }

        func observe(_ view: WKWebView) {
            progressObservation = view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                let value = view.estimatedProgress
                DispatchQueue.main.async { self?.onProgress(value) }
            }
            scrollObservation = view.scrollView.observe(\.contentOffset, options: [.new]) { [weak self, weak view] scrollView, _ in
                DispatchQueue.main.async {
                    guard let self, let view else { return }
                    // The owner's own scroll ends any restore still in progress.
                    if scrollView.isTracking || scrollView.isDragging { self.recording = true }
                    self.scheduleSave(view)
                    self.trackChrome(scrollView, in: view)
                }
            }
        }

        /// Down hides, up shows, with a little travel first so a wobble does
        /// nothing. Only the owner's own scroll counts: not the resume, and not
        /// the jump when the bar's height leaves the layout.
        private func trackChrome(_ scroll: UIScrollView, in view: WKWebView) {
            let y = scroll.contentOffset.y + scroll.adjustedContentInset.top
            defer { lastOffsetY = y }
            if y <= 8 {
                travel = 0
                setChrome(hidden: false, in: view)
                return
            }
            guard scroll.isDragging || scroll.isDecelerating else { return }
            let maxY = scroll.contentSize.height - scroll.bounds.height
                + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom
            guard y < maxY else { return } // the bounce at the bottom is not "up"
            let delta = y - lastOffsetY
            guard delta != 0 else { return }
            if (delta > 0) != (travel > 0) { travel = 0 }
            travel += delta
            // A deliberate scroll, not a nudge: further to hide than to bring back.
            if travel > 60 {
                setChrome(hidden: true, in: view)
            } else if travel < -40 {
                setChrome(hidden: false, in: view)
            }
        }

        /// Both bars back, and the scroll travel forgotten.
        func showChrome(in view: WKWebView) {
            travel = 0
            setChrome(hidden: false, in: view)
        }

        private func setChrome(hidden: Bool, in view: WKWebView) {
            guard hidden != chromeHidden else { return }
            chromeHidden = hidden
            onChromeHidden?(hidden)
            SiteChrome.set(hidden: hidden, in: view)
        }

        /// Only the story itself: a link followed from it has its own scroll.
        private func showsStory(_ view: WKWebView) -> Bool {
            guard let story = storyURL, let shown = view.url.map(canonicalArticleURL) else { return false }
            return PrefetchSettings.siteKey(shown) == PrefetchSettings.siteKey(story) && shown.path == story.path
        }

        private func currentFraction(_ view: WKWebView) -> Double {
            let scroll = view.scrollView
            return ReadingPlace.fraction(
                offsetY: scroll.contentOffset.y + scroll.adjustedContentInset.top,
                contentHeight: scroll.contentSize.height,
                viewportHeight: scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom
            )
        }

        private func scheduleSave(_ view: WKWebView) {
            guard recording, onScrollFraction != nil else { return }
            saver.poke { [weak self, weak view] in
                guard let self, let view else { return }
                self.saveFractionNow(view)
            }
        }

        func saveFractionNow(_ view: WKWebView) {
            saver.cancel()
            guard recording, showsStory(view) else { return }
            onScrollFraction?(currentFraction(view))
        }

        /// The page keeps growing after `didFinish` (images, lazy sections), so
        /// re-apply the fraction for a few seconds, then start recording.
        private func restore(in view: WKWebView) {
            guard !restoreStarted else { return }
            restoreStarted = true
            guard let target = startFraction, target > 0.005, showsStory(view) else {
                recording = true
                return
            }
            Task { @MainActor [weak self, weak view] in
                let deadline = ContinuousClock.now + ReadingPlace.webRestoreWindow
                while ContinuousClock.now < deadline {
                    guard let self, let view, !self.recording else { return }
                    let scroll = view.scrollView
                    let inset = scroll.adjustedContentInset
                    let y = ReadingPlace.offsetY(
                        for: target,
                        contentHeight: scroll.contentSize.height,
                        viewportHeight: scroll.bounds.height - inset.top - inset.bottom
                    ) - inset.top
                    if abs(scroll.contentOffset.y - y) > 2 {
                        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                self?.recording = true
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            travel = 0
            mainFrameFailed = false
            setChrome(hidden: false, in: webView)
            onPageStarted?()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if isArchive, archiveLoading { return abandonArchive(webView, reason: "did not load") }
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if isArchive, archiveLoading { return abandonArchive(webView, reason: "did not load") }
            report(error)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if navigationResponse.isForMainFrame,
               let http = navigationResponse.response as? HTTPURLResponse,
               http.statusCode >= 400 {
                mainFrameFailed = true
                Diagnostics.shared.log(.page, "HTTP \(http.statusCode) from \(Diagnostics.short(http.url))")
                // The error page still shows, so Reader is told now, not on didFinish.
                onFailure(Self.sheetURL(http.url))
                onPageFailed?()
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // An HTTP error page: already reported as a failure. No scroll
            // restore and no Reader extraction of the error page.
            guard !mainFrameFailed else { return }
            guard isArchive, archiveLoading else { return pageLoaded(webView) }
            archiveLoading = false
            let script = "(document.body && document.body.innerText || '').trim().length"
            webView.evaluateJavaScript(script) { [weak self, weak webView] result, _ in
                guard let self, let webView else { return }
                let characters = (result as? NSNumber)?.intValue ?? 0
                Diagnostics.shared.log(.page, "opened saved copy of \(Diagnostics.short(self.storyURL)): \(characters) characters of text")
                if characters < Self.archiveMinimumText {
                    self.abandonArchive(webView, reason: "blank (\(characters) characters)")
                } else {
                    self.restoreStyles(in: webView) { self.pageLoaded(webView) }
                }
            }
        }

        /// With the page's scripts off, a saved copy loses what those scripts
        /// would have switched on, and looks unstyled. Put back the two common
        /// tricks: stylesheets loaded as `media="print"` (or `rel="preload"`)
        /// and switched on by `onload`, and images whose real address waits
        /// in `data-src`/`data-srcset`. Only attributes the page itself names
        /// are set; nothing is removed.
        static let restoreStylesScript = """
        (function () {
          var css = 0, img = 0;
          document.querySelectorAll('link[onload]').forEach(function (l) {
            var on = l.getAttribute('onload') || '';
            if (l.rel === 'preload' && l.getAttribute('as') === 'style') { l.rel = 'stylesheet'; css++; }
            if (/media/.test(on) && l.media && l.media !== 'all') { l.media = 'all'; css++; }
          });
          document.querySelectorAll('img[data-src], img[data-srcset], source[data-srcset]').forEach(function (e) {
            var s = e.getAttribute('data-src'), ss = e.getAttribute('data-srcset');
            if (s && e.tagName === 'IMG' && (!e.getAttribute('src') || /^data:/.test(e.getAttribute('src')))) { e.setAttribute('src', s); img++; }
            if (ss && !e.getAttribute('srcset')) { e.setAttribute('srcset', ss); img++; }
          });
          return { css: css, img: img, sheets: document.styleSheets.length };
        })()
        """

        private func restoreStyles(in webView: WKWebView, then: @escaping () -> Void) {
            webView.evaluateJavaScript(Self.restoreStylesScript) { [weak self] result, _ in
                let r = result as? [String: Any]
                let n = { (k: String) in (r?[k] as? NSNumber)?.intValue ?? 0 }
                Diagnostics.shared.log(.page, "saved copy of \(Diagnostics.short(self?.storyURL)): \(n("sheets")) stylesheets, \(n("css")) switched on, \(n("img")) images restored")
                then()
            }
        }

        private func pageLoaded(_ webView: WKWebView) {
            loadedOK = true
            restore(in: webView)
            onPageFinished?()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Diagnostics.shared.log(.page, "web page process ended on \(Diagnostics.short(webView.url)); reloading")
            webView.reload()
        }

        /// target=_blank links open in this same view, not in Safari.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        private func report(_ error: Error) {
            let ns = error as NSError
            // -999 is a cancelled load (a redirect or a new tap), not a refusal.
            if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
            Diagnostics.shared.log(.page, "did not load \(Diagnostics.short(ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL)): error \(ns.domain) \(ns.code)")
            onFailure(Self.sheetURL(ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL))
            onPageFailed?()
        }

        /// `SFSafariViewController` only takes http and https (anything else
        /// crashes), so any other failing URL falls back to the story.
        private static func sheetURL(_ url: URL?) -> URL? {
            guard let scheme = url?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
            return url
        }
    }
}

/// `SFSafariViewController` stays inside Quiosc and can use an existing
/// Safari login. It is the fallback when a page refuses the embedded view.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// A web view whose page never moves when Quiosc's bar hides or shows.
///
/// It sits under the bars at one fixed size, and the space the bars cover is
/// a fixed scroll inset. WebKit is also told that strip is covered
/// (`obscuredContentInsets`), so the site's own sticky header sits below
/// Quiosc's bar instead of behind it. The inset is measured
/// while the bar shows and kept when it hides, so the bar slides over the
/// page instead of the page moving or re-laying out.
final class SteadyWebView: WKWebView {
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { applyInsets() } }
    }

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        scrollView.contentInsetAdjustmentBehavior = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyInsets()
    }

    private func applyInsets() {
        // The home indicator does not change with the bars.
        let bottom = window?.safeAreaInsets.bottom ?? 0
        let insets = UIEdgeInsets(top: topInset, left: 0, bottom: bottom, right: 0)
        if #available(iOS 26.0, *) {
            let covered = UIEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            if obscuredContentInsets != covered { obscuredContentInsets = covered }
        }
        let scroll = scrollView
        guard scroll.contentInset != insets else { return }
        // Only the first measurement, at the top of the page: keep the page's
        // top edge just under the bar. Mid-story nothing is moved.
        let atTop = scroll.contentOffset.y <= -scroll.contentInset.top + 1
        scroll.contentInset = insets
        scroll.verticalScrollIndicatorInsets = insets
        if atTop {
            scroll.contentOffset = CGPoint(x: scroll.contentOffset.x, y: -insets.top)
        }
    }
}
