import SwiftUI

/// Top-stories prefetch settings. Moved from Limits to Settings 2026-11-28.
struct ReadingOfflineSection: View {
    @EnvironmentObject private var prefetcher: ArchivePrefetcher
    @AppStorage(PrefetchSettings.enabledKey) private var prefetchEnabled = true
    @AppStorage(PrefetchSettings.countKey) private var prefetchCount = PrefetchSettings.defaultCount
    @AppStorage(PrefetchSettings.cellularKey) private var prefetchOnCellular = false
    @AppStorage(PrefetchSettings.keepSavedKey) private var keepSaved = true
    @AppStorage(BackgroundRefresh.lastRefreshKey) private var lastRefresh: Double = 0
    @AppStorage(BackgroundRefresh.lastOvernightKey) private var lastOvernight: Double = 0

    var body: some View {
        Section {
            Toggle("Save top stories for offline", isOn: $prefetchEnabled)
            if prefetchEnabled {
                Stepper(
                    "Top \(prefetchCount) per paper",
                    value: $prefetchCount,
                    in: PrefetchSettings.countRange,
                    step: 5
                )
                Toggle("Always keep saved stories", isOn: $keepSaved)
                Toggle("Also on cellular", isOn: $prefetchOnCellular)
                LabeledContent("Last background update") {
                    if max(lastRefresh, lastOvernight) > 0 {
                        Text(Date(timeIntervalSince1970: max(lastRefresh, lastOvernight)), format: .relative(presentation: .named))
                    } else {
                        Text("Not yet")
                    }
                }
                if prefetcher.isRunning {
                    LabeledContent("Saving…") { ProgressView() }
                } else if let summary = prefetcher.lastSummary {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Reading offline")
        } footer: {
            Text("After each refresh, on Wi-Fi, Quiosc loads each paper's top stories that open as a web page (newest first, as on its page under Papers), with your logins, and keeps a copy on this phone so they open instantly and offline. A paper is saved only after you have opened one of its stories here once, so you can log in and answer its cookie question first. Stories you save (bookmark, or read past 10%) are kept too, however old, while “Always keep saved stories” is on. Guardian and Ara stories with text are always offline. Copies are deleted with the story after 14 days (each paper keeps its 10 newest stories however old), or when you turn this off. In the background, iOS decides when Quiosc may refresh: headlines now and then, and the full refresh with saved pages usually overnight while the phone is charging. It needs Background App Refresh on for Quiosc in the iPhone's Settings, and does not run if you swipe Quiosc away.")
        }
        .onChange(of: prefetchEnabled) { _, on in
            if on {
                Task { await prefetcher.run() }
            } else {
                prefetcher.clearAll()
            }
        }
        .onChange(of: prefetchCount) { _, _ in
            Task { await prefetcher.run() }
        }
        .onChange(of: keepSaved) { _, on in
            if on { Task { await prefetcher.run() } }
        }
        .onChange(of: prefetchOnCellular) { _, on in
            if on { Task { await prefetcher.run() } }
        }
    }
}
