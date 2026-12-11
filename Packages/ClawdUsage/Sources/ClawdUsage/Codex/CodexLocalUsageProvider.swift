import Foundation

/// Codex token usage (and cost, for priced models) from local rollout logs, by local calendar day.
/// Files are re-parsed only when their size or modification date changes (in-memory cache that
/// lives as long as this provider value).
public struct CodexLocalUsageProvider: UsageProvider {
    public let id: ProviderID = .codexLocal
    public let codexHome: URL
    public let pricing: PricingTable
    private let cache = CodexUsageCache()
    private let clock: @Sendable () -> Date

    public init(codexHome: URL = CodexPlanProvider.defaultCodexHome, pricing: PricingTable) {
        self.init(codexHome: codexHome, pricing: pricing, clock: { Date() })
    }

    init(codexHome: URL, pricing: PricingTable, clock: @escaping @Sendable () -> Date) {
        self.codexHome = codexHome
        self.pricing = pricing
        self.clock = clock
    }

    public func fetch() async throws -> Snapshot {
        .spend(try await report(calendar: .current))
    }

    /// The report for an explicit calendar (tests / UTC views).
    public func report(calendar: Calendar) async throws -> SpendReport {
        let sessions = CodexPaths.sessions(codexHome)
        guard CodexPaths.isDirectory(sessions) else { throw UsageError.notConfigured }
        let now = clock()
        let events = await cache.events(sessionsDir: sessions, now: now)
        let entries = events.map { e in
            SpendEntry(
                date: e.date,
                model: e.model,
                amount: CostCalculator.openAICost(
                    model: e.model,
                    inputTokens: e.inputTokens,
                    cachedInputTokens: e.cachedInputTokens,
                    outputTokens: e.outputTokens,
                    pricing: pricing
                ),
                tokens: e.totalTokens
            )
        }
        return SpendAggregator.makeReport(
            entries: entries, now: now, calendar: calendar,
            isEstimate: true, usesUTCDays: false, budget: nil, dataAsOf: now
        )
    }
}

/// Per-file parse cache for Codex rollout logs.
actor CodexUsageCache {
    private struct Entry {
        var info: JSONLTail.FileInfo
        var events: [CodexUsageEvent]
    }

    private var entries: [String: Entry] = [:]
    static let retentionDays = 62

    func events(sessionsDir: URL, now: Date) async -> [CodexUsageEvent] {
        let cutoff = now.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
        let files = CodexRollout.rolloutFiles(sessionsDir: sessionsDir, modifiedAfter: cutoff)
        var stale: [CodexRollout.RolloutFile] = []
        var next: [String: Entry] = [:]
        for file in files {
            if let cached = entries[file.url.path], cached.info == file.info {
                next[file.url.path] = cached
            } else {
                stale.append(file)
            }
        }
        let parsed = await Self.parse(stale)
        for (file, events) in parsed {
            next[file.url.path] = Entry(info: file.info, events: events)
        }
        entries = next
        return next.values.flatMap(\.events).filter { $0.date >= cutoff }
    }

    @concurrent
    private static func parse(_ files: [CodexRollout.RolloutFile]) async -> [(CodexRollout.RolloutFile, [CodexUsageEvent])] {
        files.map { ($0, CodexRollout.tokenEvents(in: $0.url)) }
    }
}
