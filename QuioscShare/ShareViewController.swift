import UIKit
import UniformTypeIdentifiers
import WebKit

/// "Quiosc" in the share sheet. Saves the page being shared, whole, before it
/// closes, so it opens in Quiosc offline straight away:
///
/// - From Safari, `SharePage.js` hands over the page exactly as Safari shows
///   it, the owner's logins included. It is drawn in a hidden web view here,
///   which fetches its pictures and styles, and kept as a web archive.
/// - From other apps (a link only), the page is loaded here, without the
///   owner's logins: fine for free sites. When that gives no article (a
///   paywall), the app saves the page, signed in, when it next runs.
///
/// The link, the page's title and picture, and the archive's file name go in
/// the App Group inbox. The app turns them into a saved "Ad hoc" story when it
/// next opens or runs in the background: an extension can neither write to
/// the app's database (in the app's own container) nor wake the app.
final class ShareViewController: UIViewController {
    private let card = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 16
        card.translatesAutoresizingMaskIntoConstraints = false
        card.alpha = 0

        icon.tintColor = .label
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = .init(pointSize: 34, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false

        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(icon)
        card.addSubview(label)
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 240),
            icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            icon.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { @MainActor in
            let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
            let safari = await Self.safariPage(in: items)
            let link: (url: URL, title: String?)?
            if let safari {
                link = (safari.url, safari.title)
            } else {
                link = await Self.findLink(in: items)
            }
            guard let link else {
                show("Quiosc can only save web pages", symbol: "xmark.circle")
                try? await Task.sleep(for: .milliseconds(1600))
                extensionContext?.completeRequest(returningItems: nil)
                return
            }

            // Kept at once: if what follows is cut short, the link is still saved.
            var item = ShareInbox.Item(url: link.url.absoluteString, title: link.title, sharedAt: Date())
            ShareInbox.add(item)
            show("Saving the page…", symbol: "arrow.down.circle")

            let saver = PageSaver(host: view)
            if let archive = await saver.save(html: safari?.html, url: link.url) {
                item.page = Self.page(from: PageMetadata.parse(html: archive.html, pageURL: link.url))
                item.archiveFile = Self.store(archive.data)
            } else {
                item.page = await Self.fetchPage(link.url)
            }
            ShareInbox.add(item)

            let whole = item.archiveFile != nil
            if whole {
                show("Saved to Quiosc", symbol: "checkmark.circle.fill")
            } else {
                show("Link saved. Quiosc saves the page itself when it next can.", symbol: "checkmark.circle")
            }
            try? await Task.sleep(for: .milliseconds(whole ? 900 : 2000))
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func show(_ text: String, symbol: String) {
        label.text = text
        icon.image = UIImage(systemName: symbol)
        UIView.animate(withDuration: 0.2) { self.card.alpha = 1 }
    }

    /// The archive, in the App Group for the app to take. Its file name.
    private static func store(_ data: Data) -> String? {
        guard let folder = ShareInbox.pagesFolder else { return nil }
        let name = UUID().uuidString + ".webarchive"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    private static func page(from meta: PageMetadata) -> ShareInbox.Page {
        ShareInbox.Page(
            title: meta.title,
            summary: meta.summary,
            imageURL: meta.imageURL?.absoluteString,
            siteName: meta.siteName,
            author: meta.author
        )
    }

    // MARK: What was shared

    /// Safari's copy of the page, from `SharePage.js`.
    private static func safariPage(in items: [NSExtensionItem]) async -> (url: URL, title: String?, html: String)? {
        let type = UTType.propertyList.identifier
        for item in items {
            for provider in item.attachments ?? [] where provider.hasItemConformingToTypeIdentifier(type) {
                guard let loaded = try? await provider.loadItem(forTypeIdentifier: type) as? NSDictionary,
                      let results = loaded[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any],
                      let raw = results["url"] as? String, let url = URL(string: raw), isWeb(url),
                      let html = results["html"] as? String, !html.isEmpty else { continue }
                let title = (results["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (url, title?.isEmpty == false ? title : nil, html)
            }
        }
        return nil
    }

    /// The first http(s) link: a URL attachment, else a link inside shared text.
    /// The title is the share's own text when it is not just the link.
    private static func findLink(in items: [NSExtensionItem]) async -> (url: URL, title: String?)? {
        for item in items {
            let hint = [item.attributedContentText?.string, item.attributedTitle?.string]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && !$0.hasPrefix("http") }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) {
                    let url = (loaded as? URL)
                        ?? (loaded as? String).flatMap(URL.init(string:))
                        ?? (loaded as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    if let url, isWeb(url) { return (url, hint) }
                }
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
                   let url = firstLink(in: text) {
                    let rest = text.replacingOccurrences(of: url.absoluteString, with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return (url, rest.isEmpty ? hint : rest)
                }
            }
            if let text = item.attributedContentText?.string, let url = firstLink(in: text) {
                return (url, hint)
            }
        }
        return nil
    }

    /// Title, summary and picture only, when no copy of the page could be made.
    private static func fetchPage(_ url: URL) async -> ShareInbox.Page? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.waitsForConnectivity = false
        // Same as the app's QuioscHTTP.userAgent: a reader, not a browser.
        config.httpAdditionalHeaders = ["User-Agent": "Quiosc/1.0 (personal RSS reader; +quiosc)"]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        guard let fetched = try? await session.data(from: url),
              let status = (fetched.1 as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return nil }
        return page(from: PageMetadata.parse(html: PageMetadata.decode(fetched.0), pageURL: fetched.1.url ?? url))
    }

    private static func isWeb(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return (scheme == "https" || scheme == "http") && url.host != nil
    }

    private static func firstLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap(\.url).first(where: isWeb)
    }
}

/// Draws a page in a hidden web view and keeps it as a web archive: the page
/// with its pictures, styles and fonts, as Quiosc's own saved copies are.
@MainActor
private final class PageSaver: NSObject, WKNavigationDelegate, WKUIDelegate {
    /// Long enough for a heavy page's pictures on a normal connection; the
    /// share sheet says "Saving the page…" meanwhile.
    static let timeout: Duration = .seconds(20)
    /// Late layout and pictures after the load event.
    static let settle: Duration = .seconds(1)
    /// A page loaded from a bare link with less text than this is a paywall,
    /// a login or a bot check, not the story: not kept.
    static let minimumText = 1500

    private weak var host: UIView?
    private var pending: CheckedContinuation<Bool, Never>?
    private var mainFrameFailed = false

    init(host: UIView) {
        self.host = host
    }

    /// `html`: Safari's copy of the page, drawn with page scripts off (it is
    /// the page as already drawn; its scripts running again can blank it).
    /// Nil: the address is loaded as is, scripts on.
    func save(html: String?, url: URL) async -> (data: Data, html: String)? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.defaultWebpagePreferences.allowsContentJavaScript = html == nil
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        // In the window, nearly invisible: a web view off screen may not draw
        // or fetch its pictures.
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        host?.insertSubview(view, at: 0)
        defer {
            view.stopLoading()
            view.removeFromSuperview()
        }

        let loaded: Bool = await withCheckedContinuation { continuation in
            pending = continuation
            if let html {
                view.loadHTMLString(html, baseURL: url)
            } else {
                view.load(URLRequest(url: url))
            }
            Task { [weak self] in
                try? await Task.sleep(for: Self.timeout)
                self?.finish(false)
            }
        }
        guard loaded else { return nil }
        try? await Task.sleep(for: Self.settle)

        let pageHTML: String
        if let html {
            pageHTML = html
        } else {
            // Quiosc's own question to the page, which works with its scripts on.
            let text = (try? await view.evaluateJavaScript("document.body ? document.body.innerText.length : 0") as? Int) ?? 0
            guard text >= Self.minimumText else { return nil }
            pageHTML = (try? await view.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
        }

        let data: Data? = await withCheckedContinuation { continuation in
            view.createWebArchiveData { result in
                continuation.resume(returning: try? result.get())
            }
        }
        guard let data, !data.isEmpty else { return nil }
        return (data, pageHTML)
    }

    private func finish(_ ok: Bool) {
        guard let continuation = pending else { return }
        pending = nil
        continuation.resume(returning: ok)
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
        // A cancelled load is a redirect replacing it, not a failure.
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
        finish(false)
    }
}
