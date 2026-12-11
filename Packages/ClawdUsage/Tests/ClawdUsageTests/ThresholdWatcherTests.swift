import Foundation
import Testing
@testable import ClawdUsage

@Suite("ThresholdWatcher")
struct ThresholdWatcherTests {
    static let now = TestDates.iso("2026-12-11T12:00:00Z")
    static let reset = TestDates.iso("2026-12-11T15:00:00Z")

    func plan(_ used: Double, id: String = "five_hour", resetsAt: Date? = reset) -> Snapshot {
        .plan(PlanLimits(windows: [LimitWindow(id: id, label: "5-hour", usedPercent: used, resetsAt: resetsAt, windowSeconds: 18_000)]))
    }

    @Test func crossingsFireOncePerThreshold() {
        var w = ThresholdWatcher()
        #expect(w.process(.claudePlan, old: plan(70), new: plan(85), now: Self.now) == [.crossedAbove(.claudePlan, window: "five_hour", threshold: 80)])
        #expect(w.process(.claudePlan, old: plan(85), new: plan(100), now: Self.now) == [.crossedAbove(.claudePlan, window: "five_hour", threshold: 100)])
        var fresh = ThresholdWatcher()
        #expect(fresh.process(.claudePlan, old: plan(70), new: plan(100), now: Self.now) == [
            .crossedAbove(.claudePlan, window: "five_hour", threshold: 80),
            .crossedAbove(.claudePlan, window: "five_hour", threshold: 100),
        ])
    }

    @Test func boundaryIsInclusiveAboveExclusiveBelow() {
        var w = ThresholdWatcher()
        #expect(w.process(.codexPlan, old: plan(79.9), new: plan(80), now: Self.now).count == 1)
        var w2 = ThresholdWatcher()
        #expect(w2.process(.codexPlan, old: plan(80), new: plan(90), now: Self.now).isEmpty)
    }

    @Test func noEventsWithoutPreviousSnapshot() {
        var w = ThresholdWatcher()
        #expect(w.process(.claudePlan, old: nil, new: plan(95), now: Self.now).isEmpty)
        // A window that did not exist before is not compared either.
        #expect(w.process(.claudePlan, old: plan(10, id: "seven_day"), new: plan(95), now: Self.now).isEmpty)
    }

    @Test func cooldownUntilWindowResets() {
        var w = ThresholdWatcher()
        #expect(w.process(.claudePlan, old: plan(70), new: plan(85), now: Self.now).count == 1)
        #expect(w.process(.claudePlan, old: plan(85), new: plan(75), now: Self.now).isEmpty)
        #expect(w.process(.claudePlan, old: plan(75), new: plan(90), now: Self.now).isEmpty) // no re-emit
        // Sharp drop from ≥ 50 → reset.
        #expect(w.process(.claudePlan, old: plan(90), new: plan(10), now: Self.now) == [.didReset(.claudePlan, window: "five_hour")])
        #expect(w.process(.claudePlan, old: plan(10), new: plan(85), now: Self.now) == [.crossedAbove(.claudePlan, window: "five_hour", threshold: 80)])
    }

    @Test func resetDetectedWhenResetTimeAdvances() {
        var w = ThresholdWatcher()
        let later = Self.reset.addingTimeInterval(5 * 3600)
        #expect(w.process(.codexPlan, old: plan(30), new: plan(2, resetsAt: later), now: Self.now) == [.didReset(.codexPlan, window: "five_hour")])
        // Small jitter in the reset time is not a reset.
        #expect(w.process(.codexPlan, old: plan(30), new: plan(2, resetsAt: Self.reset.addingTimeInterval(60)), now: Self.now).isEmpty)
        // A moderate drop that isn't "sharp" and without a new reset time is not a reset.
        #expect(w.process(.codexPlan, old: plan(60), new: plan(40), now: Self.now).isEmpty)
    }

    @Test func providersAndWindowsAreIndependent() {
        var w = ThresholdWatcher(thresholds: [50])
        #expect(w.process(.claudePlan, old: plan(40), new: plan(60), now: Self.now).count == 1)
        #expect(w.process(.codexPlan, old: plan(40), new: plan(60), now: Self.now).count == 1)
        #expect(w.process(.claudePlan, old: plan(40, id: "seven_day"), new: plan(60, id: "seven_day"), now: Self.now).count == 1)
    }

    func spend(today: Decimal, previous: Decimal, day: Date) -> Snapshot {
        let cal = TestDates.calendar("UTC")
        let daily = (0..<30).reversed().map { offset -> DailyAmount in
            let d = cal.date(byAdding: .day, value: -offset, to: day)!
            return DailyAmount(day: d, amount: offset == 0 ? today : previous, tokens: 0)
        }
        return .spend(SpendReport(today: today, daily: daily))
    }

    @Test func spendSpikeOncePerDay() {
        var w = ThresholdWatcher()
        let day = TestDates.iso("2026-12-11T00:00:00Z")
        #expect(w.process(.anthropicAPI, old: nil, new: spend(today: 10, previous: 2, day: day), now: Self.now) == [.spendSpike(.anthropicAPI)])
        #expect(w.process(.anthropicAPI, old: nil, new: spend(today: 20, previous: 2, day: day), now: Self.now).isEmpty)
        #expect(w.process(.openAIAPI, old: nil, new: spend(today: 10, previous: 2, day: day), now: Self.now) == [.spendSpike(.openAIAPI)])
        let next = TestDates.iso("2026-12-12T00:00:00Z")
        #expect(w.process(.anthropicAPI, old: nil, new: spend(today: 10, previous: 2, day: next), now: next) == [.spendSpike(.anthropicAPI)])
    }

    @Test func noSpikeBelowFiveDollarsOrTwiceAverage() {
        var w = ThresholdWatcher()
        let day = TestDates.iso("2026-12-11T00:00:00Z")
        #expect(w.process(.claudeCode, old: nil, new: spend(today: 5, previous: 0, day: day), now: Self.now).isEmpty)
        #expect(w.process(.claudeCode, old: nil, new: spend(today: 8, previous: 4, day: day), now: Self.now).isEmpty)
        #expect(w.process(.claudeCode, old: nil, new: spend(today: Decimal(string: "8.01")!, previous: 4, day: day), now: Self.now) == [.spendSpike(.claudeCode)])
    }

    @Test func stateIsCodable() throws {
        var w = ThresholdWatcher()
        _ = w.process(.claudePlan, old: plan(70), new: plan(85), now: Self.now)
        var restored = try JSONDecoder().decode(ThresholdWatcher.self, from: JSONEncoder().encode(w))
        #expect(restored == w)
        #expect(restored.process(.claudePlan, old: plan(75), new: plan(90), now: Self.now).isEmpty)
    }
}
