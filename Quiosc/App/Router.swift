import SwiftUI

/// Named `AppTab`, not `Tab`, so it does not collide with SwiftUI's own `Tab` type (iOS 18 SDK).
enum AppTab: Hashable {
    case today, papers, saved, usage, settings
}

@MainActor
final class Router: ObservableObject {
    static let shared = Router()

    @Published var tab: AppTab = .today
    @Published var todayPath = NavigationPath()

    /// The only deep-link destination. `onOpenURL`, the notification tap, and
    /// the shield's open-Today flag all end here. Selects Today and pops it to root.
    func showToday() {
        tab = .today
        todayPath = NavigationPath()
    }

    /// v1 handles exactly one route: quiosc://today
    func handle(_ url: URL) {
        guard url.scheme == "quiosc", url.host == "today" else { return }
        showToday()
    }
}
