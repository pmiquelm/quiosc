import XCTest
@testable import Quiosc

final class CanonicalURLTests: XCTestCase {
    func testDropsTrackingFragmentAndTrailingSlash() {
        let raw = URL(string: "HTTPS://WWW.Example.com/a/b/?utm_source=x&fbclid=1&id=7#top")!
        XCTAssertEqual(canonicalArticleURL(raw).absoluteString, "https://www.example.com/a/b?id=7")
    }

    func testRemovesEmptyQuery() {
        let raw = URL(string: "https://www.example.com/story?utm_medium=rss&smid=tw")!
        XCTAssertEqual(canonicalArticleURL(raw).absoluteString, "https://www.example.com/story")
    }

    func testKeepsRootPath() {
        XCTAssertEqual(canonicalArticleURL(URL(string: "https://example.com/")!).absoluteString, "https://example.com/")
    }
}

final class TextTests: XCTestCase {
    func testPlainTextStripsTagsAndDecodesEntities() {
        XCTAssertEqual(HTMLText.plainText(fromHTML: "<p>A &amp; <em>B</em></p><p>C&#8217;s &nbsp; d</p>"), "A & B C\u{2019}s d")
    }

    func testCapTrimsOnWordBoundaryWithEllipsis() {
        let long = String(repeating: "word ", count: 100)
        let capped = Standfirst.cap(long)
        XCTAssertLessThanOrEqual(capped.count, Standfirst.maxLength)
        XCTAssertTrue(capped.hasSuffix("word…"))
    }

    func testCapLeavesShortTextAlone() {
        XCTAssertEqual(Standfirst.cap("  Short   text. "), "Short text.")
    }

    func testFirstSentence() {
        XCTAssertEqual(Standfirst.firstSentence(of: "Una frase. Una altra."), "Una frase.")
        XCTAssertEqual(Standfirst.firstSentence(of: "No full stop here"), "No full stop here")
    }

    func testDropContinueReading() {
        XCTAssertEqual(RSSMapper.dropContinueReading("A standfirst. Continue reading..."), "A standfirst.")
        XCTAssertEqual(RSSMapper.dropContinueReading("Nothing to drop"), "Nothing to drop")
    }

    func testFeedDates() {
        XCTAssertNotNil(FeedDate.parse("Mon, 02 Nov 2026 15:18:17 GMT"))
        XCTAssertNotNil(FeedDate.parse("Thu, 29 Oct 2026 13:18:17 +0000"))
        XCTAssertNotNil(FeedDate.parse("2026-11-02T05:00:12-05:00"))
        XCTAssertNotNil(FeedDate.parse("2026-11-02T15:18:17Z"))
        XCTAssertNil(FeedDate.parse("not a date"))
    }
}

final class HTMLSanitizerTests: XCTestCase {
    func testDropsScriptsIframesAndEventHandlers() {
        let html = #"<p onclick="x()">Hi <b>there</b></p><script>alert(1)</script><iframe src="https://e.com"></iframe><style>p{}</style>"#
        let out = HTMLSanitizer.clean(html)
        XCTAssertEqual(out, "<p>Hi <b>there</b></p>")
    }

    func testOnlyHttpsLinksAndImages() {
        let html = #"<p><a href="http://a.com">x</a> <a href="javascript:alert(1)">y</a> <a href="https://b.com/?q=1&amp;r=2">z</a><img src="http://i.com/a.jpg"><img src="https://i.com/b.jpg" alt="B" width="5"></p>"#
        let out = HTMLSanitizer.clean(html)
        XCTAssertTrue(out.contains(#"<a>x</a>"#))
        XCTAssertTrue(out.contains(#"<a>y</a>"#))
        XCTAssertTrue(out.contains(#"<a href="https://b.com/?q=1&amp;r=2">z</a>"#))
        XCTAssertFalse(out.contains("http://i.com"))
        XCTAssertTrue(out.contains(#"<img src="https://i.com/b.jpg" alt="B">"#))
        XCTAssertFalse(out.contains("width"))
    }

    func testUnwrapsUnknownTagsKeepingText() {
        XCTAssertEqual(HTMLSanitizer.clean("<div>a</div><div><span>b</span></div>"), "a  b")
    }

    func testNestedDroppedTag() {
        XCTAssertEqual(HTMLSanitizer.clean("<p>a</p><svg><svg></svg><text>x</text></svg><p>b</p>"), "<p>a</p><p>b</p>")
    }

    func testEmptyResultIsNil() {
        XCTAssertNil(HTMLSanitizer.sanitize("<script>only()</script><p> </p>"))
        XCTAssertNil(HTMLSanitizer.sanitize(""))
    }

    func testCommentsRemoved() {
        XCTAssertEqual(HTMLSanitizer.clean("<p>a<!-- <script>x</script> --></p>"), "<p>a</p>")
    }
}

final class APIKeyTests: XCTestCase {
    func testUnresolvedOrEmptyMeansNoKey() {
        XCTAssertNil(APIKeys.value("K", in: [:]))
        XCTAssertNil(APIKeys.value("K", in: ["K": ""]))
        XCTAssertNil(APIKeys.value("K", in: ["K": "   "]))
        XCTAssertNil(APIKeys.value("K", in: ["K": "$(GUARDIAN_API_KEY)"]))
        XCTAssertEqual(APIKeys.value("K", in: ["K": " abc123 "]), "abc123")
    }
}
