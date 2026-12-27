import SwiftUI
import WebKit

/// Renders a local HTML document built from a stored, sanitized body.
/// JavaScript off, `baseURL: nil`, and the view never navigates itself:
/// every link tap is handed to `onLink`, which opens the in-app web view.
///
/// Resume mid-story: the app (not the page; page JavaScript stays off) asks
/// this local document which paragraph is at the top, and scrolls back to it.
struct NativeReaderView: UIViewRepresentable {
    let html: String
    var startParagraph: Int? = nil
    var onParagraph: ((Int) -> Void)? = nil
    /// Lets the Usage tracker measure this page.
    var handle: WebViewHandle? = nil
    let onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(onLink: onLink)
        coordinator.startParagraph = startParagraph
        coordinator.onParagraph = onParagraph
        return coordinator
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // Images only; no reason for this view to share the publisher cookie jar.
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        // The page's own background (--bg below), so a bounce shows no seam.
        view.backgroundColor = NativeReaderPage.background
        view.scrollView.backgroundColor = NativeReaderPage.background
        setIndicatorStyle(of: view, context: context)
        context.coordinator.observe(view)
        handle?.webView = view
        view.loadHTMLString(html, baseURL: nil)
        context.coordinator.loadedHTML = html
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        setIndicatorStyle(of: view, context: context)
        context.coordinator.onLink = onLink
        context.coordinator.onParagraph = onParagraph
        if context.coordinator.loadedHTML != html {
            context.coordinator.loadedHTML = html
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    /// Left to itself, the scroll bar stayed dark on the dark page and could
    /// not be seen (owner report 2026-12-27). Reading `colorScheme` here also
    /// brings an update when the phone changes between light and dark.
    private func setIndicatorStyle(of view: WKWebView, context: Context) {
        view.scrollView.indicatorStyle = context.environment.colorScheme == .dark ? .white : .black
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.saveNow(view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLink: (URL) -> Void
        var loadedHTML = ""
        var startParagraph: Int?
        var onParagraph: ((Int) -> Void)?
        /// Off until the saved paragraph is back on screen.
        private var recording = false
        private var restored = false
        private var lastParagraph: Int?
        private lazy var saver = Debouncer(delay: ReadingPlace.debounce)
        private var scrollObservation: NSKeyValueObservation?

        init(onLink: @escaping (URL) -> Void) {
            self.onLink = onLink
        }

        func observe(_ view: WKWebView) {
            scrollObservation = view.scrollView.observe(\.contentOffset, options: [.new]) { [weak self, weak view] _, _ in
                DispatchQueue.main.async {
                    guard let self, let view, self.recording else { return }
                    self.saver.poke { [weak self, weak view] in
                        guard let self, let view else { return }
                        self.measure(view)
                    }
                }
            }
        }

        private func measure(_ view: WKWebView) {
            view.evaluateJavaScript(ReadingPlace.topParagraphScript) { [weak self] result, _ in
                guard let self, let index = (result as? NSNumber)?.intValue else { return }
                self.lastParagraph = index
                self.onParagraph?(index)
            }
        }

        /// Leaving: the view is going away, so keep the last measured place
        /// rather than waiting on a script that may never answer.
        func saveNow(_ view: WKWebView) {
            guard recording else { return }
            saver.cancel()
            if let lastParagraph { onParagraph?(lastParagraph) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !restored else { return }
            restored = true
            guard let start = startParagraph, start > 0 else {
                recording = true
                return
            }
            lastParagraph = start
            webView.evaluateJavaScript(ReadingPlace.scrollToParagraphScript(start)) { [weak self] _, _ in
                self?.recording = true
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            // The local document itself.
            if url.absoluteString == "about:blank" {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated, url.scheme == "https" {
                onLink(url)
            }
        }
    }
}

/// Wraps a sanitized body in a typeset page. Only our own CSS; nothing from the source.
enum NativeReaderPage {
    /// `--bg` of the page, light and dark. Also painted under the top bar
    /// and the status bar (`readerBackdrop()`), which the reader does not
    /// extend under: owner report 2026-12-01, a white band there in dark mode.
    static let background = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255, alpha: 1)
            : UIColor(red: 0xfb / 255, green: 0xfa / 255, blue: 0xf7 / 255, alpha: 1)
    }

    static func html(for article: Article, bodyHTML: String) -> String {
        let publication = article.publication
        let footer: String
        switch publication {
        case .guardian:
            footer = "Text from the Guardian Open Platform. <a href=\"\(escape(article.canonicalURL))\">Read on theguardian.com</a>"
        case .ara:
            footer = "Text from Ara’s RSS feed. <a href=\"\(escape(article.canonicalURL))\">Read on ara.cat</a>"
        default:
            footer = "<a href=\"\(escape(article.canonicalURL))\">Read on the publisher’s site</a>"
        }
        return document(
            lang: publication == .ara ? "ca" : "en",
            source: (publication?.displayName ?? "") + (article.section.map { " · " + $0 } ?? ""),
            title: article.title,
            standfirst: article.standfirst,
            byline: article.byline,
            bodyHTML: bodyHTML,
            footer: footer
        )
    }

    /// PROTOTYPE: the Reader view of the page open in the in-app web view.
    /// `article` is the story the screen was opened for, if any; it only
    /// fills in what the page itself did not give.
    static func html(for page: ReaderExtractor.Page, article: Article?) -> String {
        let publication = article?.publication
        return document(
            lang: page.lang ?? (publication == .ara ? "ca" : "en"),
            source: page.siteName ?? publication?.displayName ?? page.url?.host() ?? "",
            title: page.title.isEmpty ? (article?.title ?? "") : page.title,
            standfirst: "",
            byline: page.byline,
            bodyHTML: page.bodyHTML,
            footer: "Reader view of the page that is open. Nothing is saved. Turn Reader off at the top to see the site itself."
        )
    }

    /// `footer` is trusted markup we write; everything else is escaped here.
    private static func document(
        lang: String,
        source: String,
        title: String,
        standfirst: String,
        byline: String?,
        bodyHTML: String,
        footer: String
    ) -> String {
        let byline = byline.map { "<p class=\"byline\">\(escape($0))</p>" } ?? ""
        // Photos decode away from scrolling, so a big one coming on screen
        // does not stop the scroll while it is decoded.
        let bodyHTML = asyncImageDecoding(bodyHTML)
        let standfirst = standfirst.isEmpty ? "" : "<p class=\"standfirst\">\(escape(standfirst))</p>"

        return """
        <!doctype html>
        <html lang="\(lang)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; --fg: #1a1a1a; --muted: #666; --bg: #fbfaf7; --rule: #ddd; --link: #1a4fa3; }
        @media (prefers-color-scheme: dark) { :root { --fg: #ececec; --muted: #9a9a9a; --bg: #111; --rule: #333; --link: #8fb3ff; } }
        html { -webkit-text-size-adjust: 100%; }
        body { margin: 0; padding: 20px 20px 48px; background: var(--bg); color: var(--fg);
               font: 19px/1.55 "Iowan Old Style", Georgia, serif; }
        .source { font: 600 13px -apple-system, sans-serif; letter-spacing: .04em; text-transform: uppercase; color: var(--muted); margin: 0 0 8px; }
        h1 { font-size: 28px; line-height: 1.2; margin: 0 0 12px; }
        .standfirst { font-size: 20px; color: var(--muted); margin: 0 0 12px; }
        .byline { font: 14px -apple-system, sans-serif; color: var(--muted); margin: 0 0 20px; }
        article h2, article h3, article h4 { font-family: -apple-system, sans-serif; line-height: 1.25; margin: 32px 0 8px; }
        article h2 { font-size: 21px; font-weight: 700; }
        article h3 { font-size: 18px; font-weight: 700; }
        article h4 { font-size: 15px; font-weight: 600; letter-spacing: .03em; text-transform: uppercase; color: var(--muted); }
        p { margin: 0 0 16px; }
        img { max-width: 100%; height: auto; display: block; margin: 0 auto; border-radius: 4px; }
        p > img, li > img { margin: 16px auto; }
        figure { margin: 24px 0; }
        figure img + img { margin-top: 8px; }
        figcaption { margin-top: 8px; font: 14px/1.4 -apple-system, sans-serif; color: var(--muted); }
        figcaption p { margin: 0; }
        figcaption small, figure small { display: block; margin-top: 2px; font-size: 12px; letter-spacing: .02em; }
        blockquote { margin: 20px 0; padding-left: 16px; border-left: 3px solid var(--rule); color: var(--muted); }
        blockquote p:last-child { margin-bottom: 0; }
        ul, ol { padding-left: 24px; margin: 0 0 16px; }
        li { margin: 0 0 6px; }
        hr { border: 0; border-top: 1px solid var(--rule); margin: 28px 25%; }
        sub, sup { line-height: 0; }
        a { color: var(--link); }
        footer { margin-top: 36px; padding-top: 16px; border-top: 1px solid var(--rule); font: 14px -apple-system, sans-serif; color: var(--muted); }
        </style>
        </head>
        <body>
        <p class="source">\(escape(source))</p>
        <h1>\(escape(title))</h1>
        \(standfirst)
        \(byline)
        <article>\(bodyHTML)</article>
        <footer>\(footer)</footer>
        </body>
        </html>
        """
    }

    private static let imageTag = try! NSRegularExpression(pattern: "<img\\b(?![^>]*\\bdecoding=)", options: [.caseInsensitive])

    static func asyncImageDecoding(_ html: String) -> String {
        guard html.range(of: "<img", options: .caseInsensitive) != nil else { return html }
        return imageTag.stringByReplacingMatches(
            in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "<img decoding=\"async\""
        )
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

extension View {
    /// The reader's background, filling the space behind the top bar and the
    /// status bar, so what is underneath (a white publisher page) never shows.
    func readerBackdrop() -> some View {
        background { Color(uiColor: NativeReaderPage.background).ignoresSafeArea() }
    }
}
