import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import os

/// Called by iOS at interval boundaries and when a threshold is reached, even
/// when Quiosc is not running. It has a few seconds: it writes the shield and
/// a log line and returns. It never fetches news and never opens SwiftData.
final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    private let store = LimitStore()

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard activity == .daily else { return }

        SocialShield.clear()
        store.latchState = .empty
        let today = DayStamp.string()
        store.updateSettings { s in
            s.shieldsLatched = false
            s.handoffArmed = false
            s.pauseUntil = nil
            // The day counters reset only on a new day. `startMonitoring` from the
            // app (after a settings change) also starts an interval; that restart
            // must not hand out fresh pauses.
            if s.pausesDay != today {
                s.pausesDay = today
                s.pausesUsed = 0
                s.handoffPostsToday = 0
            }
        }
        store.appendLog(LimitLog.intervalStarted)
        Logger.monitor.info("daily interval started")
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        guard activity == .pause else { return }
        defer { DeviceActivityCenter().stopMonitoring([.pause]) }

        let s = store.settings
        // `intervalDidStart` for `.daily` clears pauseUntil. A nil value, or a
        // pause that began on another day, means the new day already reset the
        // latch; re-applying would shield a fresh day.
        guard let until = s.pauseUntil,
              Calendar.current.isDateInToday(until.addingTimeInterval(-PausePolicy.duration)) else { return }
        guard s.featureEnabled, s.shieldsLatched else { return }

        // The latched set only. Apps whose events never fired stay open.
        SocialShield.applyLatched(from: store)
        store.updateSettings { s in
            s.handoffArmed = true
            s.pauseUntil = nil
        }
        store.appendLog(LimitLog.pauseEnded)
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        let settings = store.settings
        guard settings.featureEnabled else { return }
        guard let selection = store.loadSelection() else {
            store.appendLog(LimitLog.selectionMissing)
            return
        }

        let ordered = store.orderedApps
        let outcome = Latching.latchedSet(
            after: event.rawValue,
            mode: settings.mode,
            current: store.latchState,
            knownDigests: Set(ordered.map(\.digest))
        )

        guard case let .latched(next, trigger) = outcome else {
            store.appendLog(LimitLog.unknownPerAppEvent)
            return
        }

        store.latchState = next
        // `apply` replaces the store's sets, so pass the accumulated latched
        // set — never the full picker selection from a per-app event.
        let targets = SocialShield.targets(for: next, ordered: ordered, selection: selection)
        SocialShield.apply(applications: targets.applications, categories: targets.categories)
        let nonEmpty = !targets.applications.isEmpty || !targets.categories.isEmpty

        store.updateSettings { s in
            switch trigger {
            case .sharedAll, .perApp:
                s.shieldsLatched = true
                s.handoffArmed = true
            case .categoriesOnly:
                if nonEmpty { s.shieldsLatched = true }
            }
        }

        switch trigger {
        case .sharedAll: store.appendLog(LimitLog.thresholdReached)
        case .categoriesOnly: store.appendLog(LimitLog.categoryThresholdReached)
        case .perApp: store.appendLog(LimitLog.perAppThresholdReached)
        }
    }
}
