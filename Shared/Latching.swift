import Foundation

/// Which apps and categories have hit their threshold today.
struct LatchState: Equatable {
    var appDigests: Set<String>
    /// The category event fired, or shared mode fired.
    var categories: Bool

    static let empty = LatchState(appDigests: [], categories: false)
}

enum LatchTrigger: Equatable {
    case sharedAll
    case categoriesOnly
    case perApp(digest: String)
}

enum LatchOutcome: Equatable {
    case latched(LatchState, LatchTrigger)
    case unknownEvent
}

/// Pure latching rules for `eventDidReachThreshold`. No tokens, no stores, so
/// the per-app branch is unit-tested without waiting for two real thresholds.
enum Latching {
    static let sharedEventName = "quiosc.shared"
    static let perAppPrefix = "quiosc.app."

    static func latchedSet(
        after eventName: String,
        mode: BudgetMode,
        current: LatchState,
        knownDigests: Set<String>
    ) -> LatchOutcome {
        if eventName == sharedEventName {
            switch mode {
            case .shared:
                // One cumulative budget: latch the whole selection.
                return .latched(LatchState(appDigests: knownDigests, categories: true), .sharedAll)
            case .perApp:
                // In per-app mode the shared event carries categories only.
                var next = current
                next.categories = true
                return .latched(next, .categoriesOnly)
            }
        }
        if eventName.hasPrefix(perAppPrefix) {
            let digest = String(eventName.dropFirst(perAppPrefix.count))
            guard knownDigests.contains(digest) else { return .unknownEvent }
            var next = current
            next.appDigests.insert(digest)
            return .latched(next, .perApp(digest: digest))
        }
        return .unknownEvent
    }
}
