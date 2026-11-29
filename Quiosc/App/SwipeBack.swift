import UIKit
import WebKit

/// UIKit switches off the swipe-from-the-left-edge "back" gesture whenever the
/// navigation bar is hidden. Web stories hide the bar while scrolling, so the
/// owner lost swipe-back there. This keeps the gesture on.
///
/// When the swipe starts on a web page that has its own history (a link was
/// followed), the web view's back gesture goes first, as before; on the story
/// itself the swipe returns to the list.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        // Not on the root screen, and not while a push or pop is still animating:
        // starting one then leaves the stack frozen.
        guard viewControllers.count > 1, transitionCoordinator == nil else { return false }
        if let webView = webView(under: gestureRecognizer), webView.canGoBack,
           webView.allowsBackForwardNavigationGestures {
            return false
        }
        return true
    }

    private func webView(under gestureRecognizer: UIGestureRecognizer) -> WKWebView? {
        guard let root = topViewController?.view else { return nil }
        var view = root.hitTest(gestureRecognizer.location(in: root), with: nil)
        while let current = view {
            if let webView = current as? WKWebView { return webView }
            view = current.superview
        }
        return nil
    }
}
