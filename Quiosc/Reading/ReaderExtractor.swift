import Foundation
import WebKit
import os

/// The app-wide Reader switch (owner request 2026-11-28). On: every web story
/// shows a typeset copy of the page that is open, in the same screen. Off: the
/// publisher's page as it is. The toolbar button and Settings flip the same value.
enum ReaderSettings {
    static let enabledKey = "reader.enabled"
    /// Owner request 2026-12-01: a saved copy opens as Reader even with the
    /// switch off, because the saved page itself looks dated. On by default.
    static let savedCopiesKey = "reader.savedCopies"

    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }
}

/// PROTOTYPE. Owner request 2026-11-28: a Reader view that works on the
/// logged-in page, because Safari's Reader sheet has its own (logged-out)
/// cookie jar and so only sees the paywall teaser.
///
/// With Reader on, each time a web story finishes loading this runs Mozilla's
/// Readability.js (bundled, Apache 2.0) over a copy of the page in the in-app
/// web view, and the story screen shows the result in the same local,
/// JavaScript-off view as the Guardian and Ara reader.
///
/// What it does not do: store the text (the result lives only while the
/// story is on screen), send it anywhere, or touch the page itself.
/// It runs in an isolated content world, so the publisher's scripts cannot see
/// it or the result. No message handler is registered.
@MainActor
enum ReaderExtractor {
    struct Page: Identifiable {
        let id = UUID()
        let title: String
        let byline: String?
        let siteName: String?
        /// The page's own language tag, when it gave a plausible one.
        let lang: String?
        let bodyHTML: String
        /// The page this was read from (the story, or a link followed from it).
        var url: URL?

        /// Words in the story itself, for its read time.
        var wordCount: Int { WordCount.count(html: bodyHTML) }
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
    /// `keepClasses` hands the class names to `HTMLSanitizer`, which uses them
    /// to drop screen-reader-only text and to set photo credits apart, then
    /// removes them.
    static let parseScript = """
    (function () {
      var article = new Readability(document.cloneNode(true), { charThreshold: 500, keepClasses: true }).parse();
      if (!article) { return null; }
      return {
        title: article.title || "",
        byline: article.byline || "",
        siteName: article.siteName || "",
        lang: article.lang || "",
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
        var extracted = Self.page(from: result)
        extracted?.url = webView.url
        return extracted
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
        return Page(
            title: text("title") ?? "",
            byline: text("byline"),
            siteName: text("siteName"),
            lang: languageTag(dict["lang"] as? String),
            bodyHTML: body
        )
    }

    /// "en", "en-GB", "ca": letters, digits and hyphens, starting with a
    /// letter. Anything else is ignored rather than written into the page.
    nonisolated static func languageTag(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespaces),
              (2...20).contains(value.count),
              value.first?.isLetter == true,
              value.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" })
        else { return nil }
        return value
    }
}

/// Lets the story screen reach the web view it is showing, for Reader.
final class WebViewHandle {
    weak var webView: WKWebView?
    /// The view is showing Quiosc's saved copy of the story, not the live page.
    var showingSavedCopy = false
}
