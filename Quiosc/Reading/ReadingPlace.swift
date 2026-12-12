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
    /// The blocks are in reading order, so it is found by halving rather than
    /// by measuring every block from the top (slow far into a long story).
    static let topParagraphScript = """
    (function () {
      var els = document.querySelectorAll('article > *');
      if (!els.length) { return 0; }
      // From i on, the first block with a box (a hidden one has none, and
      // would read as above the screen wherever it is).
      function shown(i) {
        for (; i < els.length; i++) {
          var r = els[i].getBoundingClientRect();
          if (r.width || r.height) { return { i: i, bottom: r.bottom }; }
        }
        return null;
      }
      var lo = 0, hi = els.length;
      while (lo < hi) {
        var mid = (lo + hi) >> 1, s = shown(mid);
        if (s && s.bottom > 8) { hi = mid; } else { lo = mid + 1; }
      }
      var found = lo < els.length ? shown(lo) : null;
      return found ? found.i : els.length - 1;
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

/// Runs an action once things have been quiet for a while. Scrolling reports
/// every frame; cancelling and starting a task on each one was work on the
/// main thread while it was busiest. Here a frame only moves the deadline.
/// Use it from the main thread only (the web views' delegates).
final class Debouncer {
    private let delay: Duration
    private var deadline: ContinuousClock.Instant?
    private var action: (() -> Void)?
    private var task: Task<Void, Never>?

    init(delay: Duration) {
        self.delay = delay
    }

    func poke(_ action: @escaping () -> Void) {
        self.action = action
        deadline = .now + delay
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while true {
                guard let deadline = self?.deadline else { return }
                if ContinuousClock.now >= deadline { break }
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            }
            guard let self else { return }
            let action = self.action
            self.cancel()
            action?()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        deadline = nil
        action = nil
    }
}
