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
    case articles, words

    var id: Self { self }
    var label: String { self == .articles ? "Stories" : "Words" }
}

/// The numbers behind the Usage tab. Pure, so it can be unit-tested.
struct UsageStats: Equatable {
    struct Bucket: Equatable, Identifiable {
        var start: Date
        var publication: PublicationID
        var articles: Int
        var words: Int
        var id: String { "\(start.timeIntervalSince1970)-\(publication.rawValue)" }

        func value(_ metric: UsageMetric) -> Int { metric == .articles ? articles : words }
    }

    struct Paper: Equatable, Identifiable {
        var publication: PublicationID
        var articles: Int
        var words: Int
        var id: PublicationID { publication }

        func value(_ metric: UsageMetric) -> Int { metric == .articles ? articles : words }
    }

    /// First instant of the period; the chart's left edge.
    var start: Date
    /// Start of the bucket after the one holding `now`; the chart's right edge.
    var end: Date
    var articles: Int
    var words: Int
    /// Stories opened whose text Quiosc never had, so they add nothing to `words`.
    var withoutWordCount: Int
    /// Bucket per paper with at least one story, oldest first.
    var buckets: [Bucket]
    /// Every paper, in Papers-tab order, including those with nothing read.
    var papers: [Paper]

    /// Roughly 230 words a minute.
    var readingMinutes: Int { Int((Double(words) / 230).rounded()) }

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

        let inPeriod = entries.filter { $0.openedAt >= start && $0.openedAt < end && $0.publication != nil }

        var bucketTotals: [Date: [PublicationID: (Int, Int)]] = [:]
        var paperTotals: [PublicationID: (Int, Int)] = [:]
        for entry in inPeriod {
            guard let publication = entry.publication else { continue }
            let key = calendar.dateInterval(of: unit, for: entry.openedAt)?.start ?? entry.openedAt
            let words = entry.words ?? 0
            let b = bucketTotals[key, default: [:]][publication, default: (0, 0)]
            bucketTotals[key, default: [:]][publication] = (b.0 + 1, b.1 + words)
            let p = paperTotals[publication, default: (0, 0)]
            paperTotals[publication] = (p.0 + 1, p.1 + words)
        }

        let buckets = bucketTotals.keys.sorted().flatMap { date in
            PublicationID.papersOrder.compactMap { publication -> Bucket? in
                guard let t = bucketTotals[date]?[publication] else { return nil }
                return Bucket(start: date, publication: publication, articles: t.0, words: t.1)
            }
        }
        let papers = PublicationID.papersOrder.map { publication in
            let t = paperTotals[publication] ?? (0, 0)
            return Paper(publication: publication, articles: t.0, words: t.1)
        }

        return UsageStats(
            start: start,
            end: end,
            articles: inPeriod.count,
            words: inPeriod.reduce(0) { $0 + ($1.words ?? 0) },
            withoutWordCount: inPeriod.filter { $0.words == nil }.count,
            buckets: buckets,
            papers: papers
        )
    }
}
