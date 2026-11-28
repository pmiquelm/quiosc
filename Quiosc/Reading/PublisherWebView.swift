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

    @State private var progress: Double = 0
    @State private var failed = false
    @State private var showSafari = false

    var body: some View {
        PublisherWebViewRepresentable(
            url: url,
            archiveFile: archiveFile,
            onLeaveLivePage: onLeaveLivePage,
            onProgress: { progress = $0 },
            onFailure: { failed = true }
        )
        .overlay(alignment: .top) {
            if progress > 0, progress < 1 {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            }
        }
        .overlay(alignment: .bottom) {
            // Only when the embedded page refused to load. Not on every article.
            if failed {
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
            SafariSheet(url: url)
                .ignoresSafeArea()
        }
    }
}

private struct PublisherWebViewRepresentable: UIViewRepresentable {
    let url: URL
    let archiveFile: URL?
    let onLeaveLivePage: ((WKWebView) -> Void)?
    let onProgress: (Double) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onProgress: onProgress, onFailure: onFailure, onLeaveLivePage: onLeaveLivePage)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.observe(view)
        if let archiveFile, let data = try? Data(contentsOf: archiveFile) {
            context.coordinator.isArchive = true
            view.load(data, mimeType: ArticleArchive.mimeType, characterEncodingName: "utf-8", baseURL: url)
        } else {
            view.load(URLRequest(url: url))
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onProgress = onProgress
        context.coordinator.onFailure = onFailure
        context.coordinator.onLeaveLivePage = onLeaveLivePage
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        guard !coordinator.isArchive, coordinator.loadedOK else { return }
        coordinator.onLeaveLivePage?(view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var onProgress: (Double) -> Void
        var onFailure: () -> Void
        var onLeaveLivePage: ((WKWebView) -> Void)?
        var isArchive = false
        private var mainFrameFailed = false
        /// The live page finished loading at least once without an HTTP error.
        private(set) var loadedOK = false
        private var progressObservation: NSKeyValueObservation?

        init(
            onProgress: @escaping (Double) -> Void,
            onFailure: @escaping () -> Void,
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
                onFailure()
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if !mainFrameFailed { loadedOK = true }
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
            onFailure()
        }
    }
}

/// `SFSafariViewController` stays inside Quiosc and can use an existing
/// Safari login. It is the fallback when a page refuses the embedded view,
/// and, with `reader`, the owner's Reader button: Safari's own Reader, so
/// Quiosc never rewrites or stores the page.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    var reader = false

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = reader
        return SFSafariViewController(url: url, configuration: configuration)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
