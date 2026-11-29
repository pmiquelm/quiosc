import SafariServices
import SwiftUI
import WebKit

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

    var body: some View {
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
                withAnimation(.easeInOut(duration: 0.2)) { chromeHidden = hidden }
            },
            keepsBarVisible: keepsBarVisible,
            onPageStarted: {
                failedURL = nil
                onPageStarted?()
            },
            onPageFinished: onPageFinished,
            onPageFailed: onPageFailed
        )
        .toolbar(chromeHidden && !keepsBarVisible ? .hidden : .visible, for: .navigationBar)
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
    let onPageStarted: (() -> Void)?
    let onPageFinished: (() -> Void)?
    let onPageFailed: (() -> Void)?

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
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.observe(view)
        handle?.webView = view
        let archiveData = archiveFile.flatMap { try? Data(contentsOf: $0) }
        context.coordinator.isArchive = archiveData != nil
        let url = url
        let load: () -> Void = { [weak view] in
            guard let view else { return }
            if let archiveData {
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
        context.coordinator.onProgress = onProgress
        context.coordinator.onFailure = onFailure
        context.coordinator.onLeaveLivePage = onLeaveLivePage
        context.coordinator.onScrollFraction = onScrollFraction
        context.coordinator.onChromeHidden = onChromeHidden
        context.coordinator.onPageStarted = onPageStarted
        context.coordinator.onPageFinished = onPageFinished
        context.coordinator.onPageFailed = onPageFailed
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
        private var saveTask: Task<Void, Never>?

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
            if travel > 24 {
                setChrome(hidden: true, in: view)
            } else if travel < -24 {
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
            saveTask?.cancel()
            saveTask = Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: ReadingPlace.debounce)
                guard !Task.isCancelled, let self, let view else { return }
                self.saveFractionNow(view)
            }
        }

        func saveFractionNow(_ view: WKWebView) {
            saveTask?.cancel()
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
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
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
            loadedOK = true
            restore(in: webView)
            onPageFinished?()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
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
