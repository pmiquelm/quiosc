import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import UserNotifications
import os

/// The main app's side of the limit: authorization, the picker result,
/// settings, starting/stopping monitoring, pause, feature off, debug.
/// The monitor extension is the other writer; see the writer policy in DESIGN.md.
@MainActor
final class LimitsController: ObservableObject {
    @Published private(set) var authorization: AuthorizationStatus = .notDetermined
    @Published var selection = FamilyActivitySelection()
    @Published private(set) var settings: LimitSettings
    @Published private(set) var events: [LimitEvent] = []
    @Published private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    @Published var errorMessage: String?

    private let store = LimitStore()
    private let center = DeviceActivityCenter()

    init() {
        settings = store.settings
        selection = store.loadSelection() ?? FamilyActivitySelection()
        reload()
    }

    // MARK: Derived state

    var hasSelection: Bool {
        !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty
    }

    var pausesLeftToday: Int {
        let used = settings.pausesDay == DayStamp.string() ? settings.pausesUsed : 0
        return max(0, PausePolicy.maxPerDay - used)
    }

    var isPaused: Bool {
        settings.pauseUntil.map { $0 > Date() } ?? false
    }

    var canPause: Bool {
        settings.featureEnabled && settings.shieldsLatched && !isPaused && pausesLeftToday > 0
    }

    /// iOS 26.4 added `.approvedWithDataAccess`; both mean the shield can run.
    var isAuthorized: Bool {
        if authorization == .approved { return true }
        if #available(iOS 26.4, *), authorization == .approvedWithDataAccess { return true }
        return false
    }

    /// Revocation in Settings clears the app's shields; tell the owner.
    var accessRevoked: Bool {
        settings.featureEnabled && !isAuthorized
    }

    // MARK: Refresh from App Group

    /// Re-read on every foreground: the monitor may have written in between.
    func reload() {
        authorization = AuthorizationCenter.shared.authorizationStatus
        settings = store.settings
        events = store.events.reversed()
        Task {
            notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }

    private func update(_ body: (inout LimitSettings) -> Void) {
        store.updateSettings(body)
        settings = store.settings
    }

    // MARK: Permissions

    /// Self-control on the owner's own phone, not a child account.
    func requestAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } catch {
            errorMessage = "Screen Time access was not granted: \(error.localizedDescription)"
        }
        reload()
        if AuthorizationCenter.shared.authorizationStatus == .notDetermined {
            errorMessage = "Screen Time access is still undecided. This usually means the Family Controls entitlement is missing from the signed build (a paid team is required)."
        }
    }

    /// Asked by the main app, in Limits setup, before monitoring starts.
    func requestNotificationPermission() async {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            Logger.limits.error("notification permission request failed")
        }
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: Selection and settings

    /// After every picker dismiss: encode and write, then restart monitoring.
    /// If encoding throws, monitoring is not started.
    func selectionDidChange() {
        do {
            try store.saveSelection(selection)
            store.orderedApps = try OrderedAppToken.makeList(from: selection.applicationTokens)
        } catch {
            errorMessage = "Could not save the selection: \(error.localizedDescription)"
            return
        }
        if settings.featureEnabled { restartMonitoring() }
    }

    func setMode(_ mode: BudgetMode) {
        guard mode != settings.mode else { return }
        update { $0.mode = mode }
        if settings.featureEnabled { restartMonitoring() }
    }

    func setMinutes(_ minutes: Int) {
        let clamped = min(max(minutes, MinutePolicy.range.lowerBound), MinutePolicy.range.upperBound)
        update { s in
            switch s.mode {
            case .shared: s.sharedMinutes = clamped
            case .perApp: s.perAppMinutes = clamped
            }
        }
        if settings.featureEnabled { restartMonitoring() }
    }

    func setMilestoneNotifications(_ on: Bool) {
        guard on != settings.milestoneNotifications else { return }
        update { $0.milestoneNotifications = on }
        if settings.featureEnabled { restartMonitoring() }
    }

    var currentMinutes: Int {
        settings.mode == .shared ? settings.sharedMinutes : settings.perAppMinutes
    }

    // MARK: Feature on / off

    func turnOn() async {
        guard isAuthorized else {
            errorMessage = "Allow Screen Time access first."
            return
        }
        guard hasSelection else {
            errorMessage = "Pick at least one app or category first."
            return
        }
        if notificationStatus == .notDetermined {
            await requestNotificationPermission()
        }
        update { $0.featureEnabled = true }
        restartMonitoring()
    }

    /// Stop, then start the daily activity with the current events. On a
    /// throw the feature flag goes back to false; the limit is not claimed on.
    func restartMonitoring() {
        center.stopMonitoring([.daily])
        do {
            let ordered = store.orderedApps
            let events = try MonitoringPlan.events(settings: settings, selection: selection, ordered: ordered)
            do {
                try center.startMonitoring(.daily, during: Schedules.daily, events: events)
            } catch _ where settings.milestoneNotifications {
                // The milestones quadruple the event count. If that is what iOS
                // rejects, keep the shield and drop the heads-up notifications.
                let budgetsOnly = try MonitoringPlan.events(
                    settings: settings, selection: selection, ordered: ordered, includeMilestones: false
                )
                try center.startMonitoring(.daily, during: Schedules.daily, events: budgetsOnly)
                store.appendLog(LimitLog.milestonesDropped)
            }
            store.appendLog(LimitLog.monitoringStarted)
        } catch {
            update { $0.featureEnabled = false }
            store.appendLog(LimitLog.startMonitoringFailed, error: error)
            errorMessage = "Monitoring could not start: \(error.localizedDescription). If you picked many apps, try picking fewer."
        }
        reload()
    }

    /// Feature off. Only the main app does this.
    func turnOff() {
        center.stopMonitoring([.daily, .pause])
        SocialShield.clear()
        store.latchState = .empty
        update { s in
            s.featureEnabled = false
            s.shieldsLatched = false
            s.handoffArmed = false
            s.pauseUntil = nil
        }
        store.appendLog(LimitLog.featureOff)
        reload()
    }

    // MARK: Pause

    /// 15 minutes, at most 2 per local day. Order matters: if the pause
    /// schedule is rejected, the shield stays up and the counter does not move.
    /// The monitor's `intervalDidEnd(.pause)` puts the latched set back.
    func beginPause() {
        guard settings.featureEnabled, settings.shieldsLatched else { return }
        let today = DayStamp.string()
        let used = settings.pausesDay == today ? settings.pausesUsed : 0
        guard used < PausePolicy.maxPerDay else {
            errorMessage = "No pauses left today."
            return
        }
        let start = Date()
        let end = start.addingTimeInterval(PausePolicy.duration)
        do {
            center.stopMonitoring([.pause])
            try center.startMonitoring(.pause, during: Schedules.oneShot(from: start, to: end))
        } catch {
            store.appendLog(LimitLog.pauseFailed, error: error)
            errorMessage = "The pause could not be scheduled: \(error.localizedDescription)"
            return
        }
        // Only now:
        SocialShield.clear()
        update { s in
            s.pausesUsed = used + 1
            s.pausesDay = today
            s.pauseUntil = end
        }
        store.appendLog(LimitLog.pauseScheduled)
        reload()
    }

    // MARK: Debug

    /// Applies the real shield (same named store) with the whole selection,
    /// which is what a shared-budget threshold would shield.
    func debugShield() {
        SocialShield.apply(applications: selection.applicationTokens, categories: selection.categoryTokens)
        store.latchState = LatchState(appDigests: Set(store.orderedApps.map(\.digest)), categories: true)
        update { s in
            s.shieldsLatched = true
            s.handoffArmed = true
        }
        store.appendLog(LimitLog.debugShield)
        reload()
    }

    func debugClear() {
        SocialShield.clear()
        store.latchState = .empty
        update { s in
            s.shieldsLatched = false
            s.handoffArmed = false
        }
        store.appendLog(LimitLog.debugClear)
        reload()
    }
}

/// Builds the event map for `startMonitoring(.daily, ...)`.
enum MonitoringPlan {
    enum PlanError: LocalizedError {
        case emptySelection
        var errorDescription: String? { "No apps or categories are picked" }
    }

    static func events(
        settings: LimitSettings,
        selection: FamilyActivitySelection,
        ordered: [OrderedAppToken],
        includeMilestones: Bool? = nil
    ) throws -> [DeviceActivityEvent.Name: DeviceActivityEvent] {
        let apps = selection.applicationTokens
        let categories = selection.categoryTokens
        guard !apps.isEmpty || !categories.isEmpty else { throw PlanError.emptySelection }
        let milestones = includeMilestones ?? settings.milestoneNotifications

        var map: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]

        /// The budget event plus, if on, its 25/50/75% milestones on the same apps.
        func add(
            _ name: DeviceActivityEvent.Name,
            scope: UsageMilestones.Scope,
            applications: Set<ApplicationToken>,
            categories: Set<ActivityCategoryToken>,
            minutes: Int
        ) {
            var full = DateComponents()
            full.minute = minutes
            map[name] = event(applications: applications, categories: categories, threshold: full)
            guard milestones else { return }
            for percent in UsageMilestones.percents {
                let milestone = DeviceActivityEvent.Name(UsageMilestones.eventName(percent: percent, scope: scope))
                map[milestone] = event(
                    applications: applications,
                    categories: categories,
                    threshold: UsageMilestones.threshold(percent: percent, of: minutes)
                )
            }
        }

        switch settings.mode {
        case .shared:
            // One cumulative budget across every picked app and category.
            add(.sharedBudget, scope: .shared, applications: apps, categories: categories, minutes: settings.sharedMinutes)
        case .perApp:
            for record in ordered {
                guard let token = record.token() else { continue }
                add(.perApp(digest: record.digest), scope: .app(digest: record.digest),
                    applications: [token], categories: [], minutes: settings.perAppMinutes)
            }
            // Categories have no per-app number: they stay on .sharedBudget with no apps.
            if !categories.isEmpty {
                add(.sharedBudget, scope: .shared, applications: [], categories: categories, minutes: settings.perAppMinutes)
            }
        }
        return map
    }

    static func event(
        applications: Set<ApplicationToken>,
        categories: Set<ActivityCategoryToken>,
        threshold: DateComponents
    ) -> DeviceActivityEvent {
        if #available(iOS 17.4, *) {
            // So a budget turned on at noon still counts this morning's use.
            return DeviceActivityEvent(
                applications: applications,
                categories: categories,
                webDomains: [],
                threshold: threshold,
                includesPastActivity: true
            )
        }
        // The pre-17.4 initializer already counted earlier activity in the interval.
        return DeviceActivityEvent(applications: applications, categories: categories, webDomains: [], threshold: threshold)
    }
}
