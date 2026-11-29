import Foundation

/// Heads-up notifications at 25%, 50% and 75% of the daily budget. 100% is the
/// shield itself, which already posts "Today's papers are ready".
///
/// Each milestone is its own `DeviceActivityEvent` on the daily activity, so iOS
/// calls the monitor at that point even when Quiosc is not running. Pure, so the
/// naming, thresholds and copy are unit-tested.
enum UsageMilestones {
    static let percents = [25, 50, 75]
    static let prefix = "quiosc.milestone."
    static let perAppInfix = ".app."

    /// What a milestone event is about.
    enum Scope: Equatable {
        /// Shared mode: the whole selection. Per-app mode: the categories.
        case shared
        case app(digest: String)
    }

    struct Milestone: Equatable {
        var percent: Int
        var scope: Scope
    }

    /// `quiosc.milestone.25` or `quiosc.milestone.25.app.<digest>`.
    static func eventName(percent: Int, scope: Scope) -> String {
        switch scope {
        case .shared: return "\(prefix)\(percent)"
        case let .app(digest): return "\(prefix)\(percent)\(perAppInfix)\(digest)"
        }
    }

    static func isMilestone(_ eventName: String) -> Bool {
        eventName.hasPrefix(prefix)
    }

    static func parse(_ eventName: String) -> Milestone? {
        guard isMilestone(eventName) else { return nil }
        let rest = eventName.dropFirst(prefix.count)
        if let range = rest.range(of: perAppInfix) {
            guard let percent = Int(rest[..<range.lowerBound]), percents.contains(percent) else { return nil }
            let digest = String(rest[range.upperBound...])
            guard !digest.isEmpty else { return nil }
            return Milestone(percent: percent, scope: .app(digest: digest))
        }
        guard let percent = Int(rest), percents.contains(percent) else { return nil }
        return Milestone(percent: percent, scope: .shared)
    }

    /// The threshold for `percent` of `minutes`, in whole seconds, so a
    /// 5-minute budget still gets a 75-second first milestone.
    static func threshold(percent: Int, of minutes: Int) -> DateComponents {
        let seconds = minutes * 60 * percent / 100
        var c = DateComponents()
        c.minute = seconds / 60
        c.second = seconds % 60
        return c
    }

    /// Minutes used at the milestone, rounded to the nearest minute.
    static func minutesUsed(percent: Int, of minutes: Int) -> Int {
        Int((Double(minutes * percent) / 100).rounded())
    }

    struct Copy: Equatable {
        var title: String
        var body: String
    }

    static func copy(for milestone: Milestone, budgetMinutes: Int) -> Copy {
        let used = minutesUsed(percent: milestone.percent, of: budgetMinutes)
        let left = max(0, budgetMinutes - used)
        let title = "\(milestone.percent)% of today’s time used"
        switch milestone.scope {
        case .shared:
            return Copy(
                title: title,
                body: "\(used) of \(budgetMinutes) minutes on your social apps. \(left) left before the shield."
            )
        case .app:
            // A token cannot be turned into an app name, so the copy cannot say which one.
            return Copy(
                title: title,
                body: "One of your apps has used \(used) of its \(budgetMinutes) minutes. \(left) left before it is shielded."
            )
        }
    }

    /// Whether to post. A milestone posts once per day: `startMonitoring` after
    /// a settings change counts past activity, so the same events fire again.
    /// Nothing is posted for an app (or a shared budget) that is already shielded.
    static func shouldPost(
        _ eventName: String,
        milestone: Milestone,
        settings: LimitSettings,
        latch: LatchState,
        today: String
    ) -> Bool {
        guard settings.featureEnabled, settings.milestoneNotifications else { return false }
        if settings.milestonesDay == today, settings.milestonesPosted.contains(eventName) { return false }
        switch milestone.scope {
        case .shared:
            return settings.mode == .perApp ? !latch.categories : !settings.shieldsLatched
        case let .app(digest):
            return !latch.appDigests.contains(digest)
        }
    }
}
