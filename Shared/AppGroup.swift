import Foundation

/// Identifiers shared by the app and all three extensions.
enum AppGroup {
    static let id = "group.com.miquelmir.quiosc"

    /// The App Group suite. The extensions are separate processes: the app's
    /// standard defaults, its memory, and SwiftData are all invisible to them.
    static let defaults: UserDefaults = {
        guard let defaults = UserDefaults(suiteName: id) else {
            fatalError("App Group \(id) is not configured on this target")
        }
        return defaults
    }()
}

/// App Group key names. Every reader and writer uses these constants.
enum LimitKey {
    static let settings = "limit.settings"
    static let selectionJSON = "limit.selectionJSON"
    static let orderedApps = "limit.orderedApps"
    static let latchedAppDigests = "limit.latchedAppDigests"
    static let latchedCategories = "limit.latchedCategories"
    static let events = "limit.events"
    /// Set by Shield Action before `.openParentalControlsApp`; the app reads it on launch and selects Today.
    static let openToday = "limit.openToday"
}
