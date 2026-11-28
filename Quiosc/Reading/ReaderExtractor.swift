import Foundation
import WebKit
import os

/// PROTOTYPE. Owner request 2026-11-28: a Reader view that works on the
/// logged-in page, because Safari's Reader sheet has its own (logged-out)
/// cookie jar and so only sees the paywall teaser.
///
/// On a tap, this runs Mozilla's Readability.js (bundled, Apache 2.0) over a
/// copy of the page already open in the in-app web view, and shows the result
/// in the same local, JavaScript-off view as the Guardian and Ara reader.
///
/// What it does not do: store the text (the result lives only while the sheet
/// is open), send it anywhere, run without a tap, or touch the page itself.
/// It runs in an isolated content world, so the publisher's scripts cannot see
/// it or the result. No message handler is registered.
@MainActor
enum ReaderExtractor {
    struct Page: Identifiable {
        let id = UUID()
        let title: String
        let byline: String?
        let siteName: String?
        let bodyHTML: String
    }

    /// Less text than this is a teaser or a failed parse: fall back to Safari's Reader.
    nonisolated static let minimumCharacters = 600

    private static let library: String? = {
        guard let url = Bundle.main.url(forResource: "Readability", withExtension: "js") else {
            Logger.reading.error("Readability.js missing from the bundle")
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    /// Parses a clone of the document, so the live page is left as it is.
    static let parseScript = """
    (function () {
      var article = new Readability(document.cloneNode(true), { charThreshold: 500 }).parse();
      if (!article) { return null; }
      return {
        title: article.title || "",
        byline: article.byline || "",
        siteName: article.siteName || "",
        content: article.content || ""
      };
    })()
    """

    static func extract(from webView: WKWebView) async -> Page? {
        guard let library else { return nil }
        let script = library + "\n;\n" + parseScript
        let result: Any? = await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                continuation.resume(returning: try? result.get())
            }
        }
        return page(from: result)
    }

    /// Separate from the WebKit call so it can be unit-tested.
    nonisolated static func page(from result: Any?) -> Page? {
        guard let dict = result as? [String: Any],
              let content = dict["content"] as? String,
              let body = HTMLSanitizer.sanitize(content),
              HTMLText.plainText(fromHTML: body).count >= minimumCharacters
        else { return nil }
        func text(_ key: String) -> String? {
            let value = HTMLText.plainText(fromHTML: dict[key] as? String ?? "")
            return value.isEmpty ? nil : value
        }
        return Page(title: text("title") ?? "", byline: text("byline"), siteName: text("siteName"), bodyHTML: body)
    }
}

/// Lets the story screen reach the web view it is showing, for the Reader button.
final class WebViewHandle {
    weak var webView: WKWebView?
}
