import WebKit

/// Owner request 2026-11-28: the site's own sticky header (the New Yorker's
/// logo bar with "Give a gift", the Times' masthead...) slides away while
/// scrolling down and comes back on scrolling up, together with Quiosc's bar.
///
/// What it touches: only elements pinned to the top edge (`position: fixed`
/// or `sticky`, at least half the width, under 30% of the screen tall), and
/// only with a CSS transform it removes again. It reads no text, removes
/// nothing, and never touches a paywall, login or consent box: those are
/// full-screen or at the bottom, so they never match. It runs in Quiosc's own
/// content world, so the publisher's scripts cannot see or call it.
@MainActor
enum SiteChrome {
    static let userScript = WKUserScript(
        source: script,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true,
        in: .defaultClient
    )

    static func set(hidden: Bool, in view: WKWebView) {
        view.evaluateJavaScript(
            "window.__quioscChrome ? window.__quioscChrome(\(hidden)) : false",
            in: nil,
            in: .defaultClient,
            completionHandler: nil
        )
    }

    static let script = """
    (function () {
      if (window.__quioscChrome) return;
      var HIDDEN = 'data-quiosc-hidden', BAR = 'data-quiosc-bar';
      // A web archive saved mid-scroll may still carry the marks.
      document.querySelectorAll('[' + HIDDEN + '],[' + BAR + ']').forEach(function (e) {
        e.removeAttribute(HIDDEN); e.removeAttribute(BAR);
      });
      var style = document.createElement('style');
      style.textContent =
        '[' + BAR + ']{transition:transform .4s cubic-bezier(.25,.1,.25,1),opacity .4s cubic-bezier(.25,.1,.25,1) !important;}' +
        '[' + HIDDEN + ']{transform:translateY(-100%) !important;opacity:0 !important;}';
      (document.head || document.documentElement).appendChild(style);

      var bars = [];
      function pinnedAtTop() {
        var w = window.innerWidth, h = window.innerHeight, found = [];
        [0.1, 0.5, 0.9].forEach(function (fx) {
          document.elementsFromPoint(w * fx, 4).forEach(function (el) {
            for (var n = el; n && n !== document.body && n !== document.documentElement; n = n.parentElement) {
              var pos = getComputedStyle(n).position;
              if (pos !== 'fixed' && pos !== 'sticky') continue;
              var r = n.getBoundingClientRect();
              if (r.top <= 2 && r.bottom > 0 && r.width >= w * 0.5 && r.height < h * 0.3 &&
                  found.indexOf(n) < 0) found.push(n);
            }
          });
        });
        // Outermost only: hiding the header hides what is inside it.
        return found.filter(function (n) {
          return !found.some(function (o) { return o !== n && o.contains(n); });
        });
      }

      window.__quioscChrome = function (hide) {
        if (hide) {
          // Found afresh each time: a sticky bar back in its place mid-page is not hidden.
          bars = pinnedAtTop();
          bars.forEach(function (n) { n.setAttribute(BAR, ''); });
          // Let the transition attribute apply before the transform changes.
          requestAnimationFrame(function () {
            bars.forEach(function (n) { n.setAttribute(HIDDEN, ''); });
          });
        } else {
          bars.forEach(function (n) { n.removeAttribute(HIDDEN); });
        }
        return true;
      };
    })();
    """
}
