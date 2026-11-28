import CoreGraphics
import Foundation

/// Resume mid-story (DESIGN.md "Resume mid-story"). A native story remembers
/// the paragraph at the top of the screen; a web page or web archive
/// remembers how far down it was, as a fraction, because its layout changes.
enum ReadingPlace {
    /// Writes while scrolling wait this long after the last movement.
    static let debounce: Duration = .milliseconds(800)
    /// A web page keeps growing as it lays out and lazy-loads; keep
    /// re-applying the saved fraction for this long, unless the owner scrolls.
    static let webRestoreWindow: Duration = .seconds(4)

    /// How far down a scroll view is, 0 to 1. A page shorter than the screen is at 0.
    static func fraction(offsetY: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat) -> Double {
        let scrollable = contentHeight - viewportHeight
        guard scrollable > 1 else { return 0 }
        return Double(min(max(offsetY / scrollable, 0), 1))
    }

    /// The offset that puts a saved fraction back on screen.
    static func offsetY(for fraction: Double, contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        let scrollable = max(contentHeight - viewportHeight, 0)
        return scrollable * CGFloat(min(max(fraction, 0), 1))
    }

    // MARK: Native reader (our own local document, not a publisher page)

    /// Index of the first block of `<article>` whose bottom is still on screen.
    static let topParagraphScript = """
    (function () {
      var els = document.querySelectorAll('article > *');
      for (var i = 0; i < els.length; i++) {
        if (els[i].getBoundingClientRect().bottom > 8) { return i; }
      }
      return els.length ? els.length - 1 : 0;
    })()
    """

    static func scrollToParagraphScript(_ index: Int) -> String {
        """
        (function () {
          var el = document.querySelectorAll('article > *')[\(max(index, 0))];
          if (el) { window.scrollTo(0, el.getBoundingClientRect().top + window.scrollY - 12); }
        })()
        """
    }
}
