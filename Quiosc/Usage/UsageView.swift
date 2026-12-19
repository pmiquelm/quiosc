import Charts
import SwiftData
import SwiftUI

/// Owner request 2026-11-29: stories, words read and time spent, by time and
/// by paper, and the stories left unfinished. The numbers come from
/// `ReadingLog`, which `ReadingTracker` fills while a story is on screen.
struct UsageView: View {
    @ObservedObject private var log = ReadingLog.shared
    @Environment(\.modelContext) private var context
    @AppStorage("usage.period") private var period: UsagePeriod = .week
    @AppStorage("usage.metric") private var metric: UsageMetric = .words
    @State private var confirmClear = false
    @State private var showAllAbandoned = false

    var body: some View {
        Group {
            if log.entries.isEmpty {
                ContentUnavailableView(
                    "Nothing read yet",
                    systemImage: "chart.bar",
                    description: Text("Stories you open from now on are counted here: how many, how many words you read, how long it took, and which ones you left.")
                )
            } else {
                dashboard(UsageStats.compute(log.entries, period: period))
            }
        }
        .navigationTitle("Usage")
        .articleDestinations()
        .confirmationDialog("Clear usage history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { log.clear() }
        } message: {
            Text("The counts start again from zero. Stories and saved items are not touched.")
        }
    }

    private func dashboard(_ stats: UsageStats) -> some View {
        let t = stats.totals
        return List {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(UsagePeriod.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                    GridRow {
                        total("Stories", t.stories.formatted())
                        total("Words read", t.wordsRead.formatted())
                        total("Time", Self.duration(seconds: t.seconds))
                    }
                    GridRow {
                        total("Finished", t.finished.formatted())
                        total("Abandoned", t.abandoned.formatted())
                        total("Speed", t.wordsPerMinute.map { "\($0) wpm" } ?? "–")
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                footer(t)
            }

            Section {
                Picker("Show", selection: $metric) {
                    ForEach(UsageMetric.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                chart(stats)
                    .frame(height: 220)
                    .padding(.vertical, 8)
                    .overlay {
                        if stats.buckets.isEmpty {
                            Text("Nothing read in this period")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
            } header: {
                Text(period.bucket == .day ? "Per day" : "Per month")
            }

            Section("By paper") {
                ForEach(stats.papers) { paper in
                    paperRow(paper, of: stats)
                }
            }

            if !stats.abandoned.isEmpty {
                Section {
                    let shown = showAllAbandoned ? stats.abandoned : Array(stats.abandoned.prefix(5))
                    ForEach(shown, id: \.url) { entry in
                        abandonedRow(entry)
                    }
                    if stats.abandoned.count > 5 {
                        let title: String = showAllAbandoned ? "Show fewer" : "Show all \(stats.abandoned.count)"
                        Button(title) { showAllAbandoned.toggle() }
                    }
                } header: {
                    Text("Abandoned")
                } footer: {
                    Text("Left before \(Int(ReadingLog.finishedShare * 100))% of the way through and not opened for a day. Opening one again picks up where you stopped.")
                }
            }

            Section {
                Button("Clear usage history", role: .destructive) { confirmClear = true }
            } footer: {
                Text("Words read are the words of the article itself that have been on screen, not the page’s menus or what comes after the story, and they rise no faster than about 900 words a minute, so flicking to the end is not reading it. Time counts while a story is on screen and you are using the phone; two minutes without a scroll and it stops. Kept on this iPhone only.")
            }
        }
    }

    private func footer(_ t: UsageStats.Totals) -> Text {
        var parts: [String] = []
        if t.inProgress > 0 { parts.append("\(t.inProgress) in progress") }
        if let rate = t.finishRate { parts.append("\(Int((rate * 100).rounded()))% of stories finished") }
        if t.withoutText > 0 { parts.append("\(t.withoutText) with no text to count (a paywall, or a page that did not load)") }
        return Text(verbatim: parts.joined(separator: " · "))
    }

    private func total(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(_ stats: UsageStats) -> some View {
        Chart(stats.buckets) { bucket in
            BarMark(
                x: .value("Date", bucket.start, unit: period.bucket),
                y: .value(metric.label, bucket.totals.value(metric))
            )
            .foregroundStyle(by: .value("Paper", bucket.publication.shortName))
        }
        .chartForegroundStyleScale(
            domain: PublicationID.allOrder.map(\.shortName),
            range: PublicationID.allOrder.map(\.usageColor)
        )
        .chartXScale(domain: stats.start...stats.end)
        .chartXAxis {
            AxisMarks(values: axisValues) { _ in
                AxisGridLine()
                AxisValueLabel(format: axisFormat, centered: period == .week || period == .year)
            }
        }
        .chartLegend(position: .bottom, alignment: .leading)
    }

    private var axisValues: AxisMarkValues {
        switch period {
        case .week: .stride(by: .day)
        case .month: .stride(by: .day, count: 7)
        case .year: .stride(by: .month)
        case .all: .automatic(desiredCount: 6)
        }
    }

    private var axisFormat: Date.FormatStyle {
        switch period {
        case .week: .dateTime.weekday(.narrow)
        case .month: .dateTime.day().month(.abbreviated)
        case .year: .dateTime.month(.narrow)
        case .all: .dateTime.month(.abbreviated).year(.twoDigits)
        }
    }

    private func paperRow(_ paper: UsageStats.Paper, of stats: UsageStats) -> some View {
        let t = paper.totals
        let largest = stats.papers.map { $0.totals.value(metric) }.max() ?? 0
        let share = largest > 0 ? t.value(metric) / largest : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Circle()
                    .fill(paper.publication.usageColor)
                    .frame(width: 9, height: 9)
                Text(paper.publication.displayName)
                Spacer()
                Text(Self.duration(seconds: t.seconds))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(paperLine(t))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            GeometryReader { geo in
                Capsule()
                    .fill(paper.publication.usageColor.opacity(0.85))
                    .frame(width: max(share > 0 ? 4 : 0, geo.size.width * share), height: 6)
            }
            .frame(height: 6)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func paperLine(_ t: UsageStats.Totals) -> String {
        var s = "\(t.stories.formatted()) stories · \(t.wordsRead.formatted()) words"
        if t.finished + t.abandoned > 0 {
            s += " · \(t.finished) finished, \(t.abandoned) abandoned"
        }
        return s
    }

    @ViewBuilder
    private func abandonedRow(_ entry: ReadingLog.Entry) -> some View {
        let label = VStack(alignment: .leading, spacing: 4) {
            Text(entry.title)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(entry.publication?.shortName ?? "")
                Text("·")
                Text("\(Int(((entry.progress ?? 0) * 100).rounded()))% read")
                Text("·")
                Text(entry.lastReadAt, format: .relative(presentation: .named))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ProgressView(value: entry.progress ?? 0)
                .tint(entry.publication?.usageColor ?? .accentColor)
        }
        if let article = article(for: entry.url) {
            NavigationLink(value: article) { label }
        } else {
            // Past the 14-day cleanup and not saved: only the numbers are left.
            label
        }
    }

    private func article(for url: String) -> Article? {
        var descriptor = FetchDescriptor<Article>(predicate: #Predicate { $0.canonicalURL == url })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    static func duration(seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if seconds > 0, minutes == 0 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

extension PublicationID {
    /// One color per paper, the same on the chart and the list.
    var usageColor: Color {
        switch self {
        case .economist: .red
        case .newYorker: .purple
        case .nyt: .gray
        case .guardian: .blue
        case .ara: .orange
        case .constructionPhysics: .teal
        case .claudeDev: .pink
        case .adHoc: .brown
        }
    }
}
