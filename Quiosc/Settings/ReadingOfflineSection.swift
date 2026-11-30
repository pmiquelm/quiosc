import SwiftUI

/// Top-stories prefetch settings. Moved from Limits to Settings 2026-11-28.
struct ReadingOfflineSection: View {
    @EnvironmentObject private var prefetcher: ArchivePrefetcher
    @AppStorage(PrefetchSettings.enabledKey) private var prefetchEnabled = true
    @AppStorage(PrefetchSettings.countKey) private var prefetchCount = PrefetchSettings.defaultCount
    @AppStorage(PrefetchSettings.cellularKey) private var prefetchOnCellular = false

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
                Toggle("Also on cellular", isOn: $prefetchOnCellular)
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
            Text("After each refresh, on Wi-Fi, Quiosc loads each paper's top stories that open as a web page (newest first, as on its page under Papers), with your logins, and keeps a copy on this phone so they open instantly and offline. A paper is saved only after you have opened one of its stories here once, so you can log in and answer its cookie question first. Guardian and Ara stories with text are always offline. Copies are deleted with the story after 14 days, or when you turn this off.")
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
        .onChange(of: prefetchOnCellular) { _, on in
            if on { Task { await prefetcher.run() } }
        }
    }
}
