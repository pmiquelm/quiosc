import Foundation
import FamilyControls
import ManagedSettings

/// The only code that writes shields. The app and the monitor call it; the
/// shield extensions never do. Always the named store: the unnamed
/// `ManagedSettingsStore()` is a different instance and desyncs.
enum SocialShield {
    static let storeName = ManagedSettingsStore.Name("quiosc.social")

    static func apply(applications: Set<ApplicationToken>, categories: Set<ActivityCategoryToken>) {
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = applications.isEmpty ? nil : applications
        store.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories)
    }

    static func clear() {
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = nil
        store.shield.applicationCategories = nil
    }

    /// Resolves a latch state to concrete tokens: the latched apps, plus the
    /// selection's categories only if categories are latched.
    static func targets(
        for state: LatchState,
        ordered: [OrderedAppToken],
        selection: FamilyActivitySelection?
    ) -> (applications: Set<ApplicationToken>, categories: Set<ActivityCategoryToken>) {
        let apps = Set(ordered.filter { state.appDigests.contains($0.digest) }.compactMap { $0.token() })
        let categories = state.categories ? (selection?.categoryTokens ?? []) : []
        return (apps, categories)
    }

    /// Applies exactly the latched set. Returns false when that set is empty.
    @discardableResult
    static func applyLatched(from store: LimitStore) -> Bool {
        let t = targets(for: store.latchState, ordered: store.orderedApps, selection: store.loadSelection())
        apply(applications: t.applications, categories: t.categories)
        return !t.applications.isEmpty || !t.categories.isEmpty
    }
}
