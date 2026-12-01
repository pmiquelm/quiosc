import SwiftData
import SwiftUI
import UIKit

/// Settings › Diagnostics: the state of the app right now, then the event
/// log (`Diagnostics`), as one text the owner can copy or share and send
/// for review.
struct DiagnosticsView: View {
    @Environment(\.modelContext) private var context
    @State private var lines: [String] = []
    @State private var copied = false
    @State private var confirmClear = false

    var body: some View {
        List {
            Section {
                Button {
                    UIPasteboard.general.string = report()
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                ShareLink(item: report(), subject: Text("Quiosc diagnostics")) {
                    Label("Share report", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("The report is the app’s settings and state now, then the last \(lines.count) events (refreshes, offline saving, saved copies opened, background runs). It has no article text, logins or keys. Copy it and paste it into the chat.")
            }

            Section("Latest events") {
                if lines.isEmpty {
                    Text("Nothing recorded yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(lines.suffix(100).reversed().enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }

            Section {
                Button("Clear events", role: .destructive) { confirmClear = true }
            }
        }
        .navigationTitle("Diagnostics")
        .onAppear { lines = Diagnostics.shared.allLines }
        .confirmationDialog("Clear all recorded events?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                Diagnostics.shared.clear()
                lines = []
            }
        }
    }

    private func report() -> String {
        state() + "\n\n== Events (oldest first) ==\n" + Diagnostics.shared.allLines.joined(separator: "\n")
    }

    private func state() -> String {
        let d = UserDefaults.standard
        let info = Bundle.main.infoDictionary
        var out: [String] = ["== Quiosc diagnostics =="]
        func add(_ key: String, _ value: Any) { out.append("\(key): \(value)") }
        func when(_ seconds: Double) -> String {
            seconds > 0 ? Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .shortened) : "never"
        }

        add("Report made", Date().formatted(date: .abbreviated, time: .standard))
        add("Version", "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
        add("iOS", "\(UIDevice.current.systemVersion), \(UIDevice.current.model)")
        let refresh: String
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available: refresh = "on"
        case .denied: refresh = "off"
        case .restricted: refresh = "restricted"
        @unknown default: refresh = "unknown"
        }
        add("Background App Refresh", refresh)
        add("Last hourly background refresh", when(d.double(forKey: BackgroundRefresh.lastRefreshKey)))
        add("Last overnight run", when(d.double(forKey: BackgroundRefresh.lastOvernightKey)))
        add("Reader", ReaderSettings.enabled ? "on" : "off")
        add("Saved copies in Reader", d.object(forKey: ReaderSettings.savedCopiesKey) as? Bool ?? true ? "on" : "off")
        add("Offline saving", PrefetchSettings.enabled
            ? "on, \(PrefetchSettings.count) per paper, cellular \(PrefetchSettings.allowCellular ? "allowed" : "not allowed")"
            : "off")
        let ready = PrefetchSettings.readySites.sorted()
        add("Sites opened (offline saving allowed)", ready.isEmpty ? "none" : ready.joined(separator: ", "))
        add("Archive version", d.integer(forKey: PrefetchSettings.archiveVersionKey))
        if let summary = ArchivePrefetcher.current?.lastSummary { add("Offline summary", summary) }
        add("Today", "stories from \(d.object(forKey: FilterSettings.todayMaxDaysKey) as? Int ?? FilterSettings.defaultMaxDays) days, left out: \(d.string(forKey: FilterSettings.todayExcludedKey).flatMap { $0.isEmpty ? nil : $0 } ?? "none"), muted words: \(FilterSettings.decodeWords(d.string(forKey: FilterSettings.mutedWordsKey) ?? "").count)")

        let articles = (try? context.fetch(FetchDescriptor<Article>())) ?? []
        out.append("\n== Stories ==")
        for p in PublicationID.papersOrder {
            let mine = articles.filter { $0.publication == p }
            let onDisk = mine.filter { ArticleArchive.existingFile(for: $0) != nil }.count
            let marked = mine.filter { $0.archivePath != nil }.count
            let text = mine.filter { $0.nativeBodyHTML != nil }.count
            let newest = mine.map(\.publishedAt).max().map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "–"
            out.append("\(p.shortName): \(mine.count) stories, newest \(newest), \(text) with text, \(onDisk) saved copies on disk (\(marked) marked), \(mine.filter(\.isSaved).count) saved, \(mine.filter(\.isRead).count) read")
        }
        let log = ReadingLog.shared
        out.append("Reading log: \(log.entries.count) stories, speed \(log.wordsPerMinute.map { "\(Int($0)) wpm" } ?? "not enough reading yet")")

        let feeds = (try? context.fetch(FetchDescriptor<FeedSource>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let on = feeds.filter(\.enabled)
        out.append("\n== Feeds: \(on.count) of \(feeds.count) on ==")
        for feed in on {
            let ok = feed.lastSuccessAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "never"
            let name = "\(feed.publication?.shortName ?? "?") · \(feed.sectionName)"
            out.append("\(name): last ok \(ok)" + (feed.lastError.map { ", error: \($0)" } ?? ""))
        }
        return out.joined(separator: "\n")
    }
}
