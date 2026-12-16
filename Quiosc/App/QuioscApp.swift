import SwiftData
import SwiftUI
import UIKit
import UserNotifications

@main
struct QuioscApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var router = Router.shared
    @StateObject private var limits = LimitsController()
    @StateObject private var coordinator: RefreshCoordinator
    @StateObject private var prefetcher: ArchivePrefetcher
    private let container: ModelContainer

    init() {
        let container: ModelContainer
        do {
            container = try QuioscStore.makeContainer()
        } catch {
            fatalError("SwiftData store failed to open: \(error)")
        }
        self.container = container
        let coordinator = RefreshCoordinator(container: container)
        let prefetcher = ArchivePrefetcher(container: container)
        coordinator.onRefreshFinished = { [weak prefetcher] in
            // Saving pages for offline loads full publisher pages in a hidden
            // web view, the heaviest thing the app does. Started at once, it
            // ran just as the owner came back to the app and began scrolling.
            try? await Task.sleep(for: ArchivePrefetcher.startDelay)
            await prefetcher?.run()
        }
        _coordinator = StateObject(wrappedValue: coordinator)
        _prefetcher = StateObject(wrappedValue: prefetcher)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(router)
                .environmentObject(coordinator)
                .environmentObject(prefetcher)
                .environmentObject(limits)
                .onOpenURL { router.handle($0) }
        }
        .modelContainer(container)
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        QuioscHTTP.configureImageCache()
        BackgroundRefresh.registerOvernight()
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let state = application.applicationState == .background ? "in the background" : "on screen"
        Diagnostics.shared.log(.app, "launched \(state), version \(version), iOS \(UIDevice.current.systemVersion)")
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    /// The tap launches the app; the app reads `userInfo["link"]` and routes
    /// through the same function as `onOpenURL`.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let link = response.notification.request.content.userInfo["link"] as? String,
              let url = URL(string: link) else { return }
        await MainActor.run { Router.shared.handle(url) }
    }
}
