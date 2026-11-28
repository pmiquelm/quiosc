import SwiftUI

/// Four tabs. No more.
struct RootView: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var coordinator: RefreshCoordinator
    @EnvironmentObject private var limits: LimitsController
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.todayPath) {
                TodayView()
            }
            .tabItem { Label("Today", systemImage: "newspaper") }
            .tag(AppTab.today)

            NavigationStack {
                PapersView()
            }
            .tabItem { Label("Papers", systemImage: "books.vertical") }
            .tag(AppTab.papers)

            NavigationStack {
                SavedView()
            }
            .tabItem { Label("Saved", systemImage: "bookmark") }
            .tag(AppTab.saved)

            NavigationStack {
                LimitsView()
            }
            .tabItem { Label("Limits", systemImage: "hourglass") }
            .tag(AppTab.limits)
        }
        .task {
            coordinator.prune()
            await coordinator.refreshIfStale()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // Set by the shield's primary button before it opens this app.
                let store = LimitStore()
                if store.openToday {
                    store.openToday = false
                    router.showToday()
                }
                limits.reload()
                Task { await coordinator.refreshIfStale() }
            case .background:
                BackgroundRefresh.schedule()
            default:
                break
            }
        }
    }
}
