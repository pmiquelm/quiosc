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
    private let container: ModelContainer

    init() {
        let container: ModelContainer
        do {
            container = try QuioscStore.makeContainer()
        } catch {
            fatalError("SwiftData store failed to open: \(error)")
        }
        self.container = container
        _coordinator = StateObject(wrappedValue: RefreshCoordinator(container: container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(router)
                .environmentObject(coordinator)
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
