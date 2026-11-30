import Foundation

enum BudgetMode: String, Codable, CaseIterable {
    case shared
    case perApp
}

/// Limit settings and day-scoped state. Lives in App Group UserDefaults, not
/// SwiftData, because the monitor must read it in its first milliseconds.
struct LimitSettings: Codable, Equatable {
    var featureEnabled = false
    var mode: BudgetMode = .shared
    var sharedMinutes = MinutePolicy.defaultMinutes
    var perAppMinutes = MinutePolicy.defaultMinutes
    var shieldsLatched = false
    var handoffArmed = false
    var lastHandoffAt: Date?
    var handoffPostsToday = 0
    var pausesUsed = 0
    /// yyyy-MM-dd in the phone calendar; the day `pausesUsed` and `handoffPostsToday` belong to.
    var pausesDay = ""
    var pauseUntil: Date?
    /// Notify at 25%, 50% and 75% of the budget.
    var milestoneNotifications = true
    /// Milestone event names already notified on `milestonesDay` (yyyy-MM-dd).
    var milestonesPosted: [String] = []
    var milestonesDay = ""

    static let `default` = LimitSettings()

    init() {}

    // Tolerant decoding, so adding a field later does not reset the owner's settings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LimitSettings()
        featureEnabled = try c.decodeIfPresent(Bool.self, forKey: .featureEnabled) ?? d.featureEnabled
        mode = try c.decodeIfPresent(BudgetMode.self, forKey: .mode) ?? d.mode
        sharedMinutes = try c.decodeIfPresent(Int.self, forKey: .sharedMinutes) ?? d.sharedMinutes
        perAppMinutes = try c.decodeIfPresent(Int.self, forKey: .perAppMinutes) ?? d.perAppMinutes
        shieldsLatched = try c.decodeIfPresent(Bool.self, forKey: .shieldsLatched) ?? d.shieldsLatched
        handoffArmed = try c.decodeIfPresent(Bool.self, forKey: .handoffArmed) ?? d.handoffArmed
        lastHandoffAt = try c.decodeIfPresent(Date.self, forKey: .lastHandoffAt)
        handoffPostsToday = try c.decodeIfPresent(Int.self, forKey: .handoffPostsToday) ?? d.handoffPostsToday
        pausesUsed = try c.decodeIfPresent(Int.self, forKey: .pausesUsed) ?? d.pausesUsed
        pausesDay = try c.decodeIfPresent(String.self, forKey: .pausesDay) ?? d.pausesDay
        pauseUntil = try c.decodeIfPresent(Date.self, forKey: .pauseUntil)
        milestoneNotifications = try c.decodeIfPresent(Bool.self, forKey: .milestoneNotifications) ?? d.milestoneNotifications
        milestonesPosted = try c.decodeIfPresent([String].self, forKey: .milestonesPosted) ?? d.milestonesPosted
        milestonesDay = try c.decodeIfPresent(String.self, forKey: .milestonesDay) ?? d.milestonesDay
    }
}

enum MinutePolicy {
    static let defaultMinutes = 30
    static let range = 5...180
    static let step = 5
}

enum PausePolicy {
    static let duration: TimeInterval = 15 * 60
    static let maxPerDay = 2
}

struct LimitEvent: Codable, Equatable {
    var at: Date
    var message: String
}

/// Fixed ring-buffer phrases. No article titles, no tokens, no API keys.
enum LimitLog {
    static let monitoringStarted = "monitoring started"
    static let intervalStarted = "interval started, shields cleared"
    static let thresholdReached = "threshold reached, shields applied"
    static let categoryThresholdReached = "category threshold reached"
    static let perAppThresholdReached = "per-app threshold reached"
    static let unknownPerAppEvent = "unknown per-app event"
    static let pauseScheduled = "pause scheduled"
    static let pauseFailed = "pause schedule failed"
    static let pauseEnded = "pause ended, shields reapplied"
    static let featureOff = "feature off, shields cleared"
    static let debugShield = "debug shield applied"
    static let debugClear = "debug shield cleared"
    static let notificationPosted = "notification posted"
    static let notificationFailed = "notification post failed"
    static let startMonitoringFailed = "startMonitoring failed"
    static let milestonePosted = "usage milestone notification posted"
    static let milestoneFailed = "usage milestone notification failed"
    static let milestonesDropped = "too many events: started without usage milestones"
    static let selectionMissing = "threshold reached, but no saved selection"
}

enum DayStamp {
    static func string(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// The debounce for the handoff notification. Pure, so it is unit-tested.
enum HandoffPolicy {
    static let rearmInterval: TimeInterval = 30 * 60
    static let maxPostsPerDay = 4

    static func shouldSubmit(_ s: LimitSettings, now: Date) -> Bool {
        if s.handoffArmed { return true }
        guard s.shieldsLatched, s.handoffPostsToday < maxPostsPerDay else { return false }
        guard let last = s.lastHandoffAt else { return true }
        return now.timeIntervalSince(last) >= rearmInterval
    }
}
