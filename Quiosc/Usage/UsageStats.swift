import Foundation

enum UsagePeriod: String, CaseIterable, Identifiable, Sendable {
    case week, month, year, all

    var id: Self { self }

    var label: String {
        switch self {
        case .week: "7 days"
        case .month: "30 days"
        case .year: "12 months"
        case .all: "All"
        }
    }

    /// Bars per day for the short periods, per month for the long ones.
    var bucket: Calendar.Component {
        switch self {
        case .week, .month: .day
        case .year, .all: .month
        }
    }
}

enum UsageMetric: String, CaseIterable, Identifiable, Sendable {
    case stories, words, time

    var id: Self { self }

    var label: String {
        switch self {
        case .stories: "Stories"
        case .words: "Words read"
        case .time: "Minutes"
        }
    }
}

/// The numbers behind the Usage tab. Pure, so it can be unit-tested.
///
/// Stories count on the day they were first opened. Words read and time
/// count on the day they happened, so a long read over two evenings shows
/// on both.
struct UsageStats: Equatable {
    struct Totals: Equatable {
        var stories = 0
        var wordsRead = 0
        var seconds: Double = 0
        var finished = 0
        var abandoned = 0
        var inProgress = 0
        /// Opened, but Quiosc had no text to count (a paywall, a page that did not load).
        var withoutText = 0

        var minutes: Double { seconds / 60 }

        func value(_ metric: UsageMetric) -> Double {
            switch metric {
            case .stories: Double(stories)
            case .words: Double(wordsRead)
            case .time: minutes
            }
        }

        /// Words a minute over the time spent, nil below a minute.
        var wordsPerMinute: Int? {
            guard seconds >= 60, wordsRead > 0 else { return nil }
            return Int((Double(wordsRead) / minutes).rounded())
        }

        /// Of the stories with a word count that are no longer in progress.
        var finishRate: Double? {
            let decided = finished + abandoned
            return decided > 0 ? Double(finished) / Double(decided) : nil
        }
    }

    struct Bucket: Equatable, Identifiable {
        var start: Date
        var publication: PublicationID
        var totals: Totals
        var id: String { "\(start.timeIntervalSince1970)-\(publication.rawValue)" }
    }

    struct Paper: Equatable, Identifiable {
        var publication: PublicationID
        var totals: Totals
        var id: PublicationID { publication }
    }

    /// First instant of the period; the chart's left edge.
    var start: Date
    /// Start of the bucket after the one holding `now`; the chart's right edge.
    var end: Date
    var totals: Totals
    /// Bucket per paper with something in it, oldest first.
    var buckets: [Bucket]
    /// Every paper, in Papers-tab order, including those with nothing read.
    var papers: [Paper]
    /// Opened in the period and left unfinished, most recent first.
    var abandoned: [ReadingLog.Entry]

    static func compute(
        _ entries: [ReadingLog.Entry],
        period: UsagePeriod,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> UsageStats {
        let unit = period.bucket
        let today = calendar.startOfDay(for: now)
        let thisMonth = calendar.dateInterval(of: .month, for: now)?.start ?? today

        let start: Date
        switch period {
        case .week:
            start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .month:
            start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        case .year:
            start = calendar.date(byAdding: .month, value: -11, to: thisMonth) ?? thisMonth
        case .all:
            let first = entries.map(\.openedAt).min() ?? now
            start = min(calendar.dateInterval(of: .month, for: first)?.start ?? thisMonth, thisMonth)
        }
        let current = calendar.dateInterval(of: unit, for: now)?.start ?? today
        let end = calendar.date(byAdding: unit, value: 1, to: current) ?? now
        func inPeriod(_ d: Date) -> Bool { d >= start && d < end }
        func bucketStart(_ d: Date) -> Date { calendar.dateInterval(of: unit, for: d)?.start ?? d }

        var total = Totals()
        var perBucket: [Date: [PublicationID: Totals]] = [:]
        var perPaper: [PublicationID: Totals] = [:]
        var abandoned: [ReadingLog.Entry] = []

        func add(_ publication: PublicationID, at date: Date, _ change: (inout Totals) -> Void) {
            change(&total)
            change(&perPaper[publication, default: Totals()])
            change(&perBucket[bucketStart(date), default: [:]][publication, default: Totals()])
        }

        for entry in entries {
            guard let publication = entry.publication else { continue }
            if inPeriod(entry.openedAt) {
                let isAbandoned = entry.isAbandoned(now: now)
                if isAbandoned { abandoned.append(entry) }
                add(publication, at: entry.openedAt) { t in
                    t.stories += 1
                    if entry.progress == nil {
                        t.withoutText += 1
                    } else if entry.isFinished {
                        t.finished += 1
                    } else if isAbandoned {
                        t.abandoned += 1
                    } else {
                        t.inProgress += 1
                    }
                }
            }
            for day in entry.days where inPeriod(day.date) {
                add(publication, at: day.date) { t in
                    t.wordsRead += day.wordsRead
                    t.seconds += day.seconds
                }
            }
        }

        let buckets = perBucket.keys.sorted().flatMap { date in
            PublicationID.papersOrder.compactMap { publication -> Bucket? in
                guard let t = perBucket[date]?[publication] else { return nil }
                return Bucket(start: date, publication: publication, totals: t)
            }
        }
        let papers = PublicationID.papersOrder.map { Paper(publication: $0, totals: perPaper[$0] ?? Totals()) }

        return UsageStats(
            start: start,
            end: end,
            totals: total,
            buckets: buckets,
            papers: papers,
            abandoned: abandoned.sorted { $0.lastReadAt > $1.lastReadAt }
        )
    }
}
