import Charts
import SwiftUI

/// Owner request 2026-11-29: how much was read, by time and by paper.
/// Counts come from `ReadingLog`: a story counts once, the first time it is opened.
struct UsageView: View {
    @ObservedObject private var log = ReadingLog.shared
    @AppStorage("usage.period") private var period: UsagePeriod = .week
    @AppStorage("usage.metric") private var metric: UsageMetric = .articles
    @State private var confirmClear = false

    private var stats: UsageStats { UsageStats.compute(log.entries, period: period) }

    var body: some View {
        Group {
            if log.entries.isEmpty {
                ContentUnavailableView(
                    "Nothing read yet",
                    systemImage: "chart.bar",
                    description: Text("Stories you open from now on are counted here: how many, and how many words, by day and by paper.")
                )
            } else {
                dashboard(stats)
            }
        }
        .navigationTitle("Usage")
        .confirmationDialog("Clear usage history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { log.clear() }
        } message: {
            Text("The counts start again from zero. Stories and saved items are not touched.")
        }
    }

    private func dashboard(_ stats: UsageStats) -> some View {
        List {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(UsagePeriod.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                HStack(alignment: .top) {
                    total("Stories", stats.articles.formatted())
                    total("Words", stats.words.formatted())
                    total("Reading", Self.duration(minutes: stats.readingMinutes))
                }
                .padding(.vertical, 4)
            } footer: {
                if stats.withoutWordCount > 0 {
                    Text("\(stats.withoutWordCount) of these stories had no text Quiosc could count (a paywall, or a page that did not load), so they add no words.")
                }
            }

            Section {
                Picker("Show", selection: $metric) {
                    ForEach(UsageMetric.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                chart(stats)
                    .frame(height: 220)
                    .overlay {
                        if stats.buckets.isEmpty {
                            Text("Nothing read in this period")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
            } header: {
                Text(period.bucket == .day ? "Per day" : "Per month")
            }

            Section("By paper") {
                ForEach(stats.papers) { paper in
                    paperRow(paper, of: stats)
                }
            }

            Section {
                Button("Clear usage history", role: .destructive) { confirmClear = true }
            } footer: {
                Text("A story counts once, the first time you open it, with all the words in its text whether or not you read to the end. Words come from the paper’s own text for the Guardian and Ara, and from the Reader copy of the page for the others. Kept on this iPhone only.")
            }
        }
    }

    private func total(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.semibold))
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
                y: .value(metric.label, bucket.value(metric))
            )
            .foregroundStyle(by: .value("Paper", bucket.publication.shortName))
        }
        .chartForegroundStyleScale(
            domain: PublicationID.papersOrder.map(\.shortName),
            range: PublicationID.papersOrder.map(\.usageColor)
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
        let largest = stats.papers.map { $0.value(metric) }.max() ?? 0
        let share = largest > 0 ? Double(paper.value(metric)) / Double(largest) : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Circle()
                    .fill(paper.publication.usageColor)
                    .frame(width: 9, height: 9)
                Text(paper.publication.displayName)
                Spacer()
                Text("\(paper.articles.formatted()) stories · \(paper.words.formatted()) words")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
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

    static func duration(minutes: Int) -> String {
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
        }
    }
}
