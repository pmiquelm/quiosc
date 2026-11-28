import BackgroundTasks
import Foundation
import os

/// Best effort only. Do not promise new papers while the phone is locked.
enum BackgroundRefresh {
    static let identifier = "com.miquelmir.quiosc.refresh"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Logger.refresh.info("background refresh not scheduled: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    static func run() async {
        schedule()
        await RefreshCoordinator.current?.refreshAll()
    }
}
