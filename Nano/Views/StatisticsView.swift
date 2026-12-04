import Charts
import SwiftUI

// The island usage page's statistics: a row of facts, tokens by day per
// model, and a year of days. Built from `NanoTokenStatistics`.

/// Four small facts under the usage headline.
struct UsageStatTiles: View {
    let stats: NanoTokenStatistics

    var body: some View {
        HStack(spacing: 6) {
            tile("Active days", "\(stats.activeDays)/\(stats.days.count)")
            tile(
                "Busiest day",
                stats.busiestDay.map { AgentModuleView.compact($0.counts.total) } ?? "—",
                help: stats.busiestDay.map { $0.date.formatted(.dateTime.day().month(.abbreviated)) }
            )
            tile(
                "Cache hits",
                stats.cacheHitRate.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—",
                help: String(localized: "Share of input read from cache, which costs a fraction of fresh input.")
            )
            tile("Streak", String(localized: "\(stats.streak) days"))
        }
    }

    private func tile(_ title: LocalizedStringKey, _ value: String, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(help ?? "")
    }
}

/// Tokens by day, stacked by model: the heaviest models in colour, the rest
/// grey.
struct UsageModelChart: View {
    let stats: NanoTokenStatistics

    private struct Bar: Identifiable {
        let date: Date
        let model: String
        let tokens: Int
        var id: String { "\(date.timeIntervalSince1970)|\(model)" }
    }

    var body: some View {
        let bars = stats.days.flatMap { day in
            stats.chartModels.compactMap { model in
                day.models[model].flatMap { $0 > 0 ? Bar(date: day.date, model: model, tokens: $0) : nil }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Tokens by day")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
            Chart(bars) { bar in
                BarMark(
                    x: .value("Day", bar.date, unit: .day),
                    y: .value("Tokens", bar.tokens)
                )
                .foregroundStyle(by: .value("Model", bar.model))
                .cornerRadius(2)
            }
            .chartForegroundStyleScale(domain: stats.chartModels, range: Self.palette(stats.chartModels.count))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel {
                        if let tokens = value.as(Int.self) {
                            Text(AgentModuleView.compact(tokens)).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .frame(height: 96)
            legend
        }
    }

    private var legend: some View {
        let colors = Self.palette(stats.chartModels.count)
        return NanoFlowLayout(spacing: 10) {
            ForEach(Array(stats.chartModels.enumerated()), id: \.element) { index, model in
                HStack(spacing: 4) {
                    Circle().fill(colors[index]).frame(width: 6, height: 6)
                    Text(model)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
    }

    /// Distinct hues for the chart's models; "Other models", when there is
    /// one, is grey.
    static func palette(_ count: Int) -> [Color] {
        let hues: [Color] = [
            Color(red: 0.36, green: 0.55, blue: 0.98), Color(red: 0.95, green: 0.55, blue: 0.25),
            Color(red: 0.30, green: 0.75, blue: 0.55), Color(red: 0.75, green: 0.45, blue: 0.90),
            Color(red: 0.95, green: 0.75, blue: 0.25), Color(red: 0.90, green: 0.40, blue: 0.50),
        ]
        guard count > 0 else { return [] }
        var colors = (0..<count).map { hues[$0 % hues.count] }
        if count > 5 { colors[count - 1] = .gray }
        return colors
    }
}

/// A year of days as week columns, brighter for heavier days. Cells size
/// themselves to the width they are given.
struct StatisticsHeatmap: View {
    let days: [NanoTokenStatistics.Day]

    var body: some View {
        let calendar = Calendar.current
        let peak = Double(days.map(\.counts.total).max() ?? 0)
        // Pad the first column so each row is one weekday.
        let lead = days.first.map { (calendar.component(.weekday, from: $0.date) - calendar.firstWeekday + 7) % 7 } ?? 0
        let cells: [NanoTokenStatistics.Day?] = Array(repeating: nil, count: lead) + days.map { $0 }
        let weeks = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        let gap: CGFloat = 2

        VStack(alignment: .leading, spacing: 6) {
            Text("Last year")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
            // As wide as the page: square cells, so the height follows the
            // width (a column is a cell and a gap wide, a row likewise).
            GeometryReader { proxy in
                let side = max(3, (proxy.size.width - gap * CGFloat(weeks.count - 1)) / CGFloat(max(weeks.count, 1)))
                HStack(alignment: .top, spacing: gap) {
                    ForEach(weeks.indices, id: \.self) { column in
                        VStack(spacing: gap) {
                            ForEach(weeks[column].indices, id: \.self) { row in
                                cell(weeks[column][row], peak: peak, side: side)
                            }
                        }
                    }
                }
            }
            .aspectRatio(CGFloat(max(weeks.count, 1)) / 7, contentMode: .fit)
        }
    }

    @ViewBuilder
    private func cell(_ day: NanoTokenStatistics.Day?, peak: Double, side: CGFloat) -> some View {
        let size = side
        if let day {
            let tokens = day.counts.total
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(tokens == 0 || peak == 0
                      ? Color.white.opacity(0.07)
                      : Color(red: 0.36, green: 0.55, blue: 0.98).opacity(0.3 + 0.7 * sqrt(Double(tokens) / peak)))
                .frame(width: size, height: size)
                .help("\(day.date.formatted(date: .abbreviated, time: .omitted)) · \(AgentModuleView.compact(tokens)) tokens")
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }
}
