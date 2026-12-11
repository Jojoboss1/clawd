import Foundation

public enum UsageEvent: Sendable, Equatable {
    /// A plan window went from below `threshold` to at/above it.
    case crossedAbove(ProviderID, window: String, threshold: Double)
    /// A plan window reset (usage dropped sharply or the reset time moved forward).
    case didReset(ProviderID, window: String)
    /// Today's spend is more than twice the previous 7-day average (and over $5).
    case spendSpike(ProviderID)
}

/// Turns successive snapshots into notification-worthy events.
///
/// - Plan windows (matched by `LimitWindow.id`): `.crossedAbove` when `old < t ≤ new`, at most once per
///   (provider, window, threshold) until that window resets; `.didReset` when `old ≥ 50` and
///   `new < old − 30`, or when `resetsAt` moved forward and the new value is small. No crossing
///   events are emitted without an `old` snapshot (e.g. right after launch).
/// - Spend: `.spendSpike` at most once per provider per day.
public struct ThresholdWatcher: Sendable, Codable, Equatable {
    public var thresholds: [Double]
    private var fired: Set<String> = []
    private var lastSpikeDay: [String: Date] = [:]

    /// A reset time moving forward by more than this counts as a new window.
    static let resetAdvanceTolerance: TimeInterval = 10 * 60
    /// "Small" usage right after a reset.
    static let smallUsage: Double = 10

    public init(thresholds: [Double] = [80, 100]) {
        self.thresholds = thresholds.sorted()
    }

    public mutating func process(_ id: ProviderID, old: Snapshot?, new: Snapshot, now: Date) -> [UsageEvent] {
        switch new {
        case .plan(let newPlan):
            return processPlan(id, old: old?.planLimits, new: newPlan)
        case .spend(let report):
            return processSpend(id, report: report, now: now)
        }
    }

    private mutating func processPlan(_ id: ProviderID, old: PlanLimits?, new: PlanLimits) -> [UsageEvent] {
        guard let old else { return [] }
        var events: [UsageEvent] = []
        let oldByID = Dictionary(old.windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for window in new.windows {
            guard let previous = oldByID[window.id] else { continue }
            let oldUsed = previous.usedPercent
            let newUsed = window.usedPercent

            let droppedSharply = oldUsed >= 50 && newUsed < oldUsed - 30
            var resetAdvanced = false
            if let before = previous.resetsAt, let after = window.resetsAt,
               after.timeIntervalSince(before) > Self.resetAdvanceTolerance,
               newUsed < Self.smallUsage, newUsed < oldUsed {
                resetAdvanced = true
            }
            if droppedSharply || resetAdvanced {
                events.append(.didReset(id, window: window.id))
                let prefix = Self.key(id, window.id, nil)
                fired = fired.filter { !$0.hasPrefix(prefix) }
                continue
            }

            for t in thresholds where oldUsed < t && t <= newUsed {
                let key = Self.key(id, window.id, t)
                if fired.insert(key).inserted {
                    events.append(.crossedAbove(id, window: window.id, threshold: t))
                }
            }
        }
        return events
    }

    private mutating func processSpend(_ id: ProviderID, report: SpendReport, now: Date) -> [UsageEvent] {
        guard report.daily.count >= 2 else { return [] }
        let previous = report.daily.dropLast().suffix(7)
        let average = previous.reduce(Decimal(0)) { $0 + $1.amount } / 7
        let today = report.today
        guard today > 5, today > average * 2 else { return [] }
        let day = report.daily.last?.day ?? now
        if let last = lastSpikeDay[id.rawValue], last == day { return [] }
        lastSpikeDay[id.rawValue] = day
        return [.spendSpike(id)]
    }

    private static func key(_ id: ProviderID, _ window: String, _ threshold: Double?) -> String {
        let base = "\(id.rawValue)|\(window)|"
        guard let threshold else { return base }
        return base + String(threshold)
    }
}
