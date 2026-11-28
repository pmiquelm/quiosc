import Foundation
import DeviceActivity

extension DeviceActivityName {
    static let daily = Self("quiosc.daily")
    static let pause = Self("quiosc.pause")
}

extension DeviceActivityEvent.Name {
    static let sharedBudget = Self(Latching.sharedEventName)

    /// Stable name for one application token. `digest` is the first 32 hex
    /// characters of SHA-256 over that token's encoded bytes. Never an index
    /// into `Set<ApplicationToken>`, which has no stable order.
    static func perApp(digest: String) -> Self {
        Self(Latching.perAppPrefix + digest)
    }
}

enum Schedules {
    /// One repeating daily interval. Deliberately not a full 24-hour span:
    /// midnight-to-midnight is a known way to make `startMonitoring` throw.
    static let daily = DeviceActivitySchedule(
        intervalStart: DateComponents(hour: 0, minute: 0, second: 0),
        intervalEnd: DateComponents(hour: 23, minute: 59, second: 59),
        repeats: true,
        warningTime: nil
    )

    /// A one-shot interval in the current calendar (used by the pause).
    static func oneShot(from start: Date, to end: Date, calendar: Calendar = .current) -> DeviceActivitySchedule {
        let parts: Set<Calendar.Component> = [.hour, .minute, .second]
        return DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(parts, from: start),
            intervalEnd: calendar.dateComponents(parts, from: end),
            repeats: false,
            warningTime: nil
        )
    }
}
