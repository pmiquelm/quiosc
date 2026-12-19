import Foundation

/// Pages sent to Quiosc from the share sheet, waiting for the app.
///
/// The share extension cannot open the app's SwiftData store (it lives in the
/// app's own container, see `QuioscStore.storeURL`), so it only appends the
/// link here, in the App Group. The app takes them out when it next comes to
/// the front and saves each one as an "Ad hoc" story.
enum ShareInbox {
    static let key = "share.inbox"

    struct Item: Codable, Equatable, Sendable {
        var url: String
        /// What the sharing app called the page (Safari: its title). A hint;
        /// the page's own title replaces it once fetched.
        var title: String?
        var sharedAt: Date
        /// Filled in by the share extension from the page itself, so the
        /// story is complete the moment the app takes it, offline included.
        /// Nil if the page could not be fetched; the app then tries again.
        var page: Page?
        /// A whole copy of the page (web archive, pictures included), made by
        /// the share extension: file name in `pagesFolder`. The app moves it
        /// to its own storage and opens it offline.
        var archiveFile: String?
    }

    /// The page's own title, summary, picture, site name and author.
    struct Page: Codable, Equatable, Sendable {
        var title: String?
        var summary: String?
        var imageURL: String?
        var siteName: String?
        var author: String?
    }

    /// Where the share extension leaves web archives for the app. Plain
    /// files written whole (no database: see `QuioscStore.storeURL`).
    static var pagesFolder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)?
            .appendingPathComponent("SharedPages", isDirectory: true)
    }

    static func add(_ item: Item, defaults: UserDefaults = AppGroup.defaults) {
        var items = read(defaults)
        items.removeAll { $0.url == item.url }
        items.append(item)
        write(items, defaults)
    }

    /// Everything waiting, oldest first, and empties the inbox.
    static func takeAll(defaults: UserDefaults = AppGroup.defaults) -> [Item] {
        let items = read(defaults)
        if !items.isEmpty { defaults.removeObject(forKey: key) }
        return items
    }

    private static func read(_ defaults: UserDefaults) -> [Item] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    private static func write(_ items: [Item], _ defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: key)
    }
}
