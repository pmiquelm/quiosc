import Foundation
import FamilyControls

/// Typed access to the App Group. Used by the app and the extensions alike.
struct LimitStore {
    static let maxEvents = 50

    let defaults: UserDefaults

    init(defaults: UserDefaults = AppGroup.defaults) {
        self.defaults = defaults
    }

    var settings: LimitSettings {
        get { decode(LimitSettings.self, forKey: LimitKey.settings) ?? .default }
        nonmutating set { encode(newValue, forKey: LimitKey.settings) }
    }

    func updateSettings(_ body: (inout LimitSettings) -> Void) {
        var s = settings
        body(&s)
        settings = s
    }

    // MARK: Selection

    /// Raw `FamilyActivitySelection` JSON. Stored apart from `LimitSettings`
    /// so a settings edit never rewrites tokens.
    func loadSelection() -> FamilyActivitySelection? {
        decode(FamilyActivitySelection.self, forKey: LimitKey.selectionJSON)
    }

    func saveSelection(_ selection: FamilyActivitySelection) throws {
        let data = try JSONEncoder().encode(selection)
        defaults.set(data, forKey: LimitKey.selectionJSON)
    }

    var orderedApps: [OrderedAppToken] {
        get { decode([OrderedAppToken].self, forKey: LimitKey.orderedApps) ?? [] }
        nonmutating set { encode(newValue, forKey: LimitKey.orderedApps) }
    }

    // MARK: Latch

    var latchedAppDigests: [String] {
        get { defaults.stringArray(forKey: LimitKey.latchedAppDigests) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: LimitKey.latchedAppDigests) }
    }

    var latchedCategories: Bool {
        get { defaults.bool(forKey: LimitKey.latchedCategories) }
        nonmutating set { defaults.set(newValue, forKey: LimitKey.latchedCategories) }
    }

    var latchState: LatchState {
        get { LatchState(appDigests: Set(latchedAppDigests), categories: latchedCategories) }
        nonmutating set {
            latchedAppDigests = newValue.appDigests.sorted()
            latchedCategories = newValue.categories
        }
    }

    var openToday: Bool {
        get { defaults.bool(forKey: LimitKey.openToday) }
        nonmutating set { defaults.set(newValue, forKey: LimitKey.openToday) }
    }

    // MARK: Ring buffer

    var events: [LimitEvent] {
        decode([LimitEvent].self, forKey: LimitKey.events) ?? []
    }

    func appendLog(_ message: String, at date: Date = Date()) {
        var all = events
        all.append(LimitEvent(at: date, message: message))
        if all.count > Self.maxEvents {
            all.removeFirst(all.count - Self.maxEvents)
        }
        encode(all, forKey: LimitKey.events)
    }

    func appendLog(_ message: String, error: Error) {
        appendLog("\(message): \(error.localizedDescription)")
    }

    // MARK: Coding

    private func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func encode<T: Encodable>(_ value: T, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
