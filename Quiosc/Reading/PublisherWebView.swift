import SafariServices
import SwiftUI
import WebKit

/// The publisher's own page, inside Quiosc. `WKWebsiteDataStore.default()`
/// is this app's own cookie jar (not Safari's): the owner logs in once per
/// site and the login persists. No cookie export, no JavaScript bridge, no
/// user-agent spoof, no scraping of the page.
struct PublisherWebView: View {
    let url: URL

    @State private var progress: Double = 0
    @State private var failed = false
    @State private var showSafari = false

    var body: some View {
        PublisherWebViewRepresentable(
            url: url,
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
    let onProgress: (Double) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onProgress: onProgress, onFailure: onFailure)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.observe(view)
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onProgress = onProgress
        context.coordinator.onFailure = onFailure
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var onProgress: (Double) -> Void
        var onFailure: () -> Void
        private var progressObservation: NSKeyValueObservation?

        init(onProgress: @escaping (Double) -> Void, onFailure: @escaping () -> Void) {
            self.onProgress = onProgress
            self.onFailure = onFailure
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
                onFailure()
            }
            decisionHandler(.allow)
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
/// Safari login. It is the fallback, not the reading path.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
