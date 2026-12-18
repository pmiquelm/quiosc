import BackgroundTasks
import Foundation
import os

/// Two background jobs, both best effort: iOS decides when (and whether)
/// they run, and runs neither if the owner swipes Quiosc away or turns off
/// Background App Refresh. Do not promise new papers at a clock time.
///
/// - `identifier` (`BGAppRefreshTask`): a short headline refresh, about hourly
///   at the earliest. Seconds of time, so no saved pages.
/// - `overnightIdentifier` (`BGProcessingTask`, DESIGN.md "Overnight cache"):
///   on Wi-Fi or any network, and only while charging, usually overnight. A
///   full refresh (headlines, Guardian and Ara text), then the same offline
///   queue as in the app, until iOS calls time.
enum BackgroundRefresh {
    static let identifier = "com.miquelmir.quiosc.refresh"
    static let overnightIdentifier = "com.miquelmir.quiosc.overnight"

    /// When each job last ran, for Settings › Reading offline, so the owner
    /// can see whether iOS ran them at all. Seconds since 1970.
    static let lastRefreshKey = "background.lastRefresh"
    static let lastOvernightKey = "background.lastOvernight"

    /// Both, whenever the app leaves the screen and after each run.
    static func schedule() {
        let refresh = BGAppRefreshTaskRequest(identifier: identifier)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        submit(refresh)

        let overnight = BGProcessingTaskRequest(identifier: overnightIdentifier)
        overnight.requiresNetworkConnectivity = true
        overnight.requiresExternalPower = true
        overnight.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 60 * 60)
        submit(overnight)
    }

    private static func submit(_ request: BGTaskRequest) {
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Logger.refresh.info("\(request.identifier, privacy: .public) not scheduled: \(String(describing: type(of: error)), privacy: .public)")
            Diagnostics.shared.log(.background, "\(request.identifier.split(separator: ".").last ?? "") not scheduled: \(error.localizedDescription)")
        }
    }

    static func run() async {
        Diagnostics.shared.log(.background, "hourly refresh started")
        schedule()
        await importShared()
        await RefreshCoordinator.current?.refreshAll()
        Diagnostics.shared.log(.background, "hourly refresh finished")
        Diagnostics.shared.flush()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastRefreshKey)
    }

    /// Pages shared to Quiosc since it last ran, so they are stories (and,
    /// overnight, saved for offline) before the owner opens the app.
    @MainActor
    private static func importShared() async {
        guard let context = RefreshCoordinator.current?.container.mainContext else { return }
        await AdHocImport.run(context: context)
    }

    /// Must be called before the app finishes launching.
    static func registerOvernight() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: overnightIdentifier, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            Task { @MainActor in runOvernight(task) }
        }
    }

    @MainActor
    private static func runOvernight(_ task: BGProcessingTask) {
        Diagnostics.shared.log(.background, "overnight run started")
        schedule()
        let work = Task { @MainActor in
            await importShared()
            // Without the prefetch hook: the queue runs here, in this task.
            await RefreshCoordinator.current?.refreshAll(thenPrefetch: false)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastOvernightKey)
            await ArchivePrefetcher.current?.run(inBackground: true)
            Logger.refresh.info("overnight run finished, cancelled: \(Task.isCancelled, privacy: .public)")
            Diagnostics.shared.log(.background, Task.isCancelled ? "overnight run stopped by iOS (time ran out)" : "overnight run finished")
            Diagnostics.shared.flush()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            Task { @MainActor in
                Diagnostics.shared.log(.background, "overnight run: iOS asked to stop")
                work.cancel()
                ArchivePrefetcher.current?.stopCurrentPage()
            }
        }
    }
}
