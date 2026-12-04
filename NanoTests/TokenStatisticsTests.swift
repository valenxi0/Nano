import XCTest
@testable import Nano

final class TokenStatisticsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return calendar
    }()

    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15))!
    }

    private func row(
        _ day: String, _ model: String, provider: String = "claude",
        input: Int = 0, cacheRead: Int = 0, output: Int = 0, cost: Int = 0, priced: Bool = true
    ) -> NanoTokenRollup {
        NanoTokenRollup(
            provider: provider, day: day, model: model,
            counts: NanoTokenCounts(freshInput: input, cacheRead: cacheRead, output: output),
            costNanos: cost, priced: priced
        )
    }

    private func make(_ rows: [NanoTokenRollup], days: Int, series: Int = 5) -> NanoTokenStatistics {
        NanoTokenStatistics.make(rows: rows, days: days, today: today, calendar: calendar, chartSeries: series) { $0 }
    }

    func testRangeCountsBackFromTodayAndFillsEmptyDays() {
        let stats = make([
            row("2026-12-02", "opus", output: 100, cost: 5),
            row("2026-11-26", "opus", output: 50, cost: 2),
            row("2026-11-25", "opus", output: 999),
        ], days: 7)

        XCTAssertEqual(stats.days.map(\.day), [
            "2026-11-26", "2026-11-27", "2026-11-28", "2026-11-29", "2026-11-30", "2026-12-01", "2026-12-02",
        ])
        XCTAssertEqual(stats.counts.total, 150, "a day before the range is left out")
        XCTAssertEqual(stats.costNanos, 7)
        XCTAssertEqual(stats.activeDays, 2)
        XCTAssertEqual(stats.busiestDay?.day, "2026-12-02")
    }

    func testAgentsAndModelsAreRankedByTokens() {
        let stats = make([
            row("2026-12-01", "gpt", provider: "codex", output: 300, cost: 1),
            row("2026-12-01", "opus", output: 100, cost: 9),
            row("2026-12-02", "opus", output: 100, cost: 9),
            row("2026-12-02", "mystery", provider: "kimi", output: 10, priced: false),
        ], days: 7)

        XCTAssertEqual(stats.providers.map(\.name), ["codex", "claude", "kimi"])
        XCTAssertEqual(stats.models.map(\.name), ["gpt", "opus", "mystery"])
        XCTAssertEqual(stats.models[1].counts.total, 200)
        XCTAssertFalse(stats.models[2].priced)
        XCTAssertEqual(stats.unpricedModels, ["mystery"])
    }

    func testLightModelsFoldIntoOneChartSeries() {
        let stats = make([
            row("2026-12-02", "a", output: 50),
            row("2026-12-02", "b", output: 40),
            row("2026-12-02", "c", output: 5),
            row("2026-12-02", "d", output: 3),
        ], days: 1, series: 2)

        XCTAssertEqual(stats.chartModels, ["a", "b", NanoTokenStatistics.otherModels])
        XCTAssertEqual(stats.days.last?.models, ["a": 50, "b": 40, NanoTokenStatistics.otherModels: 8])
    }

    func testCacheHitRateIsTheCachedShareOfInput() {
        let stats = make([row("2026-12-02", "opus", input: 25, cacheRead: 75, output: 1000)], days: 1)
        XCTAssertEqual(stats.cacheHitRate ?? 0, 0.75, accuracy: 0.0001)
        XCTAssertNil(make([], days: 1).cacheHitRate)
    }

    func testStreakCountsBackFromTodayOrYesterday() {
        let worked = ["2026-11-28", "2026-11-29", "2026-11-30", "2026-12-01"]
        let untilYesterday = make(worked.map { row($0, "opus", output: 1) }, days: 7)
        XCTAssertEqual(untilYesterday.streak, 4, "today with nothing yet does not break it")

        let withToday = make((worked + ["2026-12-02"]).map { row($0, "opus", output: 1) }, days: 7)
        XCTAssertEqual(withToday.streak, 5)

        let gap = make(["2026-11-29", "2026-12-02"].map { row($0, "opus", output: 1) }, days: 7)
        XCTAssertEqual(gap.streak, 1)
        XCTAssertEqual(make([], days: 7).streak, 0)
    }
}

@MainActor
final class UsageStatisticsRangeTests: XCTestCase {
    func testThePickersRangesBecomeDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        calendar.firstWeekday = 2
        // Wednesday 2 December 2026.
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15))!
        XCTAssertEqual(AgentUsageDetailView.statisticsDays(for: .today, now: now, calendar: calendar), 1)
        XCTAssertEqual(AgentUsageDetailView.statisticsDays(for: .week, now: now, calendar: calendar), 3)
        XCTAssertEqual(AgentUsageDetailView.statisticsDays(for: .month, now: now, calendar: calendar), 2)
        XCTAssertEqual(AgentUsageDetailView.statisticsDays(for: .lifetime, now: now, calendar: calendar), 365)
    }
}
