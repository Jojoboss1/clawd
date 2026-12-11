import Foundation

/// Estimated Claude Code spend from local logs (local calendar days).
public struct ClaudeCodeCostProvider: UsageProvider {
    public let id: ProviderID = .claudeCode
    public let index: ClaudeLogIndex
    public let pricing: PricingTable

    public init(index: ClaudeLogIndex, pricing: PricingTable) {
        self.index = index
        self.pricing = pricing
    }

    /// Refreshes the index (incremental) and returns a `.spend` report.
    /// Throws `.notConfigured` when no Claude Code log folder exists.
    public func fetch() async throws -> Snapshot {
        guard !index.roots.isEmpty else { throw UsageError.notConfigured }
        await index.refresh()
        let report = await index.report(pricing: pricing, now: Date(), calendar: .current)
        return .spend(report)
    }
}
