import Foundation

/// The island usage page's statistics, read from the ledger's per-day,
/// per-model rows. Pure: built from rows and a date, so it is tested without
/// a ledger or a clock.
struct NanoTokenStatistics: Equatable, Sendable {
    struct Day: Equatable, Sendable, Identifiable {
        let day: String
        let date: Date
        var counts = NanoTokenCounts()
        var costNanos = 0
        /// Tokens by display model name.
        var models: [String: Int] = [:]
        var id: String { day }
    }

    struct Share: Equatable, Sendable, Identifiable {
        let name: String
        var counts = NanoTokenCounts()
        var costNanos = 0
        var priced = true
        var id: String { name }
    }

    /// Every day of the range, oldest first, empty days as zero.
    let days: [Day]
    let counts: NanoTokenCounts
    let costNanos: Int
    /// Raw model ids with no published rate in the range.
    let unpricedModels: Set<String>
    let providers: [Share]
    let models: [Share]
    /// The chart's series: the heaviest models by name, the rest as one.
    let chartModels: [String]

    var activeDays: Int { days.filter { $0.counts.total > 0 }.count }
    var busiestDay: Day? {
        days.max { $0.counts.total < $1.counts.total }.flatMap { $0.counts.total > 0 ? $0 : nil }
    }

    /// Share of input that was read from cache, the cheap part.
    var cacheHitRate: Double? {
        let input = counts.freshInput + counts.cacheRead + counts.cacheWrite5m + counts.cacheWrite1h
        return input > 0 ? Double(counts.cacheRead) / Double(input) : nil
    }

    /// Days in a row with work, ending today, or yesterday when today has
    /// none yet.
    var streak: Int {
        var run = days.reversed().drop { $0.counts.total == 0 && $0.date == days.last?.date }
        var count = 0
        while let day = run.first, day.counts.total > 0 {
            count += 1
            run = run.dropFirst()
        }
        return count
    }

    static let otherModels = String(localized: "Other models")

    static func make(
        rows: some Sequence<NanoTokenRollup>,
        days: Int,
        today: Date = Date(),
        calendar: Calendar = .current,
        chartSeries: Int = 5,
        name: (String) -> String
    ) -> Self {
        let start = calendar.startOfDay(for: today)
        var series: [Day] = (0..<max(days, 1)).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: start).map {
                Day(day: dayString($0, calendar: calendar), date: $0)
            }
        }
        let index = Dictionary(uniqueKeysWithValues: series.enumerated().map { ($0.element.day, $0.offset) })

        var counts = NanoTokenCounts()
        var cost = 0
        var unpriced: Set<String> = []
        var providers: [String: Share] = [:]
        var models: [String: Share] = [:]

        for row in rows {
            guard let at = index[row.day] else { continue }
            let model = name(row.model)
            series[at].counts += row.counts
            series[at].costNanos += row.costNanos
            series[at].models[model, default: 0] += row.counts.total
            counts += row.counts
            cost += row.costNanos
            if !row.priced { unpriced.insert(row.model) }
            providers[row.provider, default: Share(name: row.provider)].add(row)
            models[model, default: Share(name: model)].add(row)
        }

        let byWeight: (Share, Share) -> Bool = {
            $0.counts.total != $1.counts.total ? $0.counts.total > $1.counts.total : $0.name < $1.name
        }
        let rankedModels = models.values.filter { $0.counts.total > 0 }.sorted(by: byWeight)
        var chart = rankedModels.prefix(chartSeries).map(\.name)
        if rankedModels.count > chartSeries {
            let kept = Set(chart)
            for at in series.indices {
                var folded: [String: Int] = [:]
                for (model, tokens) in series[at].models {
                    folded[kept.contains(model) ? model : otherModels, default: 0] += tokens
                }
                series[at].models = folded
            }
            chart.append(otherModels)
        }

        return Self(
            days: series,
            counts: counts,
            costNanos: cost,
            unpricedModels: unpriced,
            providers: providers.values.filter { $0.counts.total > 0 }.sorted(by: byWeight),
            models: rankedModels,
            chartModels: chart
        )
    }

    private static func dayString(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

private extension NanoTokenStatistics.Share {
    mutating func add(_ row: NanoTokenRollup) {
        counts += row.counts
        costNanos += row.costNanos
        priced = priced && row.priced
    }
}
