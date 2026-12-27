import Foundation
import WebKit

/// Owner request 2026-11-30: an estimated read time on every row, and
/// "x/y min" once a story is under way.
///
/// The minutes come from, in order:
/// 1. the paper's own figure, when its page states one (`publisherMinutes`,
///    from the page's schema.org `timeRequired` or a "N min read" meta tag);
/// 2. the article's word count at the owner's own reading speed (from the
///    Usage log), or `defaultWordsPerMinute` until there is enough of it.
///
/// The word count comes from the Guardian API's `wordcount`, the text Ara puts
/// in its feed, the page's schema.org `wordCount`, the story's text when a copy
/// is saved on the phone, or the story itself once it has been on screen (the
/// same count the Usage tab uses).
enum ReadTime {
    /// A typical adult reading non-fiction on a screen.
    static let defaultWordsPerMinute = 230.0
    /// Reading time measured before the owner's own speed is used.
    static let minimumSecondsForSpeed: Double = 10 * 60
    /// The owner's speed is kept inside this, so one odd session (a skim,
    /// a story left open) cannot make every estimate silly.
    static let speedRange = 120.0...600.0
    /// Started past this share, and not finished: show "x/y min".
    static let startedShare = 0.02

    /// Words per minute over everything in the Usage log, or nil with too
    /// little reading to go on.
    static func personalWordsPerMinute(_ entries: [ReadingLog.Entry]) -> Double? {
        var words = 0
        var seconds = 0.0
        for e in entries {
            words += e.wordsRead
            seconds += e.seconds
        }
        guard seconds >= minimumSecondsForSpeed, words > 0 else { return nil }
        let wpm = Double(words) / (seconds / 60)
        return min(max(wpm, speedRange.lowerBound), speedRange.upperBound)
    }

    static func minutes(words: Int, wordsPerMinute: Double) -> Int {
        max(1, Int((Double(words) / max(wordsPerMinute, 1)).rounded()))
    }

    /// The figure on a row: the paper's own minutes, else words at the owner's speed.
    static func totalMinutes(publisherMinutes: Int?, words: Int?, wordsPerMinute: Double?) -> Int? {
        if let publisherMinutes, publisherMinutes > 0 { return publisherMinutes }
        guard let words, words > 0 else { return nil }
        return minutes(words: words, wordsPerMinute: wordsPerMinute ?? defaultWordsPerMinute)
    }

    /// "6 min", or "2/6 min" for a story under way; nil without a word count.
    static func isUnderway(progress: Double?, finished: Bool) -> Bool {
        guard let progress else { return false }
        return !finished && progress >= startedShare
    }

    static func label(total: Int?, progress: Double?, finished: Bool) -> String? {
        guard let total else { return nil }
        if isUnderway(progress: progress, finished: finished), let progress {
            let done = min(total, Int((Double(total) * progress).rounded()))
            return "\(done)/\(total) min"
        }
        return "\(total) min"
    }

    // MARK: What the page says about itself

    struct PageFacts: Equatable {
        var minutes: Int?
        var words: Int?
    }

    /// Reads only the page's own metadata: schema.org JSON-LD (`timeRequired`,
    /// `wordCount`) and a "reading time" label in Twitter's card tags. Runs in
    /// Quiosc's own content world; nothing on the page changes.
    static let pageFactsScript = """
    (function () {
      var out = { time: null, words: null, label: null };
      function visit(o, depth) {
        if (!o || typeof o !== 'object' || depth > 6) { return; }
        if (Array.isArray(o)) { for (var i = 0; i < o.length; i++) { visit(o[i], depth + 1); } return; }
        if (out.time === null && typeof o.timeRequired === 'string') { out.time = o.timeRequired; }
        if (out.words === null && (typeof o.wordCount === 'number' || typeof o.wordCount === 'string')) { out.words = String(o.wordCount); }
        for (var k in o) { if (k === '@graph' || k === 'mainEntity' || k === 'mainEntityOfPage') { visit(o[k], depth + 1); } }
      }
      var ld = document.querySelectorAll('script[type="application/ld+json"]');
      for (var i = 0; i < ld.length; i++) { try { visit(JSON.parse(ld[i].textContent), 0); } catch (e) {} }
      for (var n = 1; n <= 4; n++) {
        var l = document.querySelector('meta[name="twitter:label' + n + '"]');
        var d = document.querySelector('meta[name="twitter:data' + n + '"]');
        if (l && d && /read/i.test(l.content || '')) { out.label = d.content || null; break; }
      }
      return out;
    })()
    """

    @MainActor
    static func pageFacts(in view: WKWebView) async -> PageFacts? {
        let result: Any? = await withCheckedContinuation { continuation in
            view.evaluateJavaScript(pageFactsScript, in: nil, in: .defaultClient) { result in
                continuation.resume(returning: try? result.get())
            }
        }
        return pageFacts(from: result)
    }

    /// Separate from WebKit so it can be unit-tested.
    static func pageFacts(from result: Any?) -> PageFacts? {
        guard let dict = result as? [String: Any] else { return nil }
        var facts = PageFacts()
        if let time = dict["time"] as? String { facts.minutes = isoMinutes(time) }
        if facts.minutes == nil, let label = dict["label"] as? String { facts.minutes = labelMinutes(label) }
        if let words = (dict["words"] as? String).flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
           (50...100_000).contains(words) {
            facts.words = words
        }
        if let m = facts.minutes, !(1...240).contains(m) { facts.minutes = nil }
        return facts.minutes == nil && facts.words == nil ? nil : facts
    }

    /// "PT5M", "PT1H5M", "PT90S" → whole minutes (at least 1).
    static func isoMinutes(_ s: String) -> Int? {
        let upper = s.uppercased().trimmingCharacters(in: .whitespaces)
        guard upper.hasPrefix("PT") else { return nil }
        var seconds = 0.0
        var number = ""
        for ch in upper.dropFirst(2) {
            if ch.isNumber || ch == "." {
                number.append(ch)
                continue
            }
            guard let value = Double(number) else { return nil }
            switch ch {
            case "H": seconds += value * 3600
            case "M": seconds += value * 60
            case "S": seconds += value
            default: return nil
            }
            number = ""
        }
        guard number.isEmpty, seconds > 0 else { return nil }
        return max(1, Int((seconds / 60).rounded()))
    }

    /// "6 minutes", "6 min read", "6 minuts" → 6.
    static func labelMinutes(_ s: String) -> Int? {
        let digits = s.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard let value = Int(digits), s.range(of: "min", options: .caseInsensitive) != nil else { return nil }
        return value
    }
}

/// Words the same way the Usage tracker counts them: whitespace-separated
/// pieces with at least one letter or digit.
enum WordCount {
    static func count(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace)
            .filter { word in word.contains { $0.isLetter || $0.isNumber } }
            .count
    }

    static func count(html: String) -> Int {
        count(HTMLText.plainText(fromHTML: html))
    }
}

extension Article {
    /// The paper's own minutes always win; its word count only fills a gap
    /// (the count made on screen is of exactly what Quiosc shows).
    func apply(_ facts: ReadTime.PageFacts) {
        if let m = facts.minutes, publisherMinutes != m { publisherMinutes = m }
        if let w = facts.words, wordCount == nil { wordCount = w }
    }
}
