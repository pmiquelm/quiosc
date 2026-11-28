import Foundation
import UserNotifications

/// Posts "Today's papers are ready" when a shield is displayed. Tapping it
/// opens Quiosc on Today. Posted here — not from the monitor, not from Shield
/// Action — because this is the process that runs when the shield appears.
enum HandoffNotification {
    static let identifier = "quiosc.handoff"

    /// Decides synchronously, submits `add`, and returns without waiting.
    static func scheduleIfNeeded(store: LimitStore = LimitStore(), now: Date = Date()) {
        var s = store.settings
        guard HandoffPolicy.shouldSubmit(s, now: now) else { return }

        // The debounce state is written before `add`, so two configuration
        // calls in the same second cannot both submit. `lastHandoffAt` is
        // stamped at submission time for the same reason.
        s.handoffArmed = false
        s.lastHandoffAt = now
        store.settings = s

        let content = UNMutableNotificationContent()
        content.title = "Today's papers are ready"
        content.body = "Open Quiosc. The social apps stay shielded for today."
        content.sound = .default
        // No article title, no token, no key.
        content.userInfo = ["link": "quiosc://today"]

        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )

        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.add(request) { error in
            // Runs later, if the extension is still alive.
            if let error {
                store.appendLog(LimitLog.notificationFailed, error: error)
            } else {
                store.updateSettings { $0.handoffPostsToday += 1 }
                store.appendLog(LimitLog.notificationPosted)
            }
        }
    }
}
