import Foundation

/// Claude subscription limits (5-hour and weekly windows), as Claude Code reports them.
///
/// Two local sources, no login, no Keychain and no network: the small file Clawd's status line script
/// writes after Claude Code replies (see `ClaudeStatusLine`), and the copy of the same numbers Claude
/// Code keeps for `/usage` (see `ClaudeUsageCache`). Each window comes from whichever is newer.
public actor ClaudePlanProvider: UsageProvider {
    public nonisolated let id: ProviderID = .claudePlan

    private let statusLine: ClaudeStatusLine
    private let usageCache: ClaudeUsageCache
    private let clock: @Sendable () -> Date

    public init(statusLine: ClaudeStatusLine, usageCache: ClaudeUsageCache = ClaudeUsageCache()) {
        self.init(statusLine: statusLine, usageCache: usageCache, clock: { Date() })
    }

    init(statusLine: ClaudeStatusLine, usageCache: ClaudeUsageCache, clock: @escaping @Sendable () -> Date) {
        self.statusLine = statusLine
        self.usageCache = usageCache
        self.clock = clock
    }

    public func fetch() async throws -> Snapshot {
        guard statusLine.state() == .installed else { throw UsageError.notConfigured }
        let now = clock()
        let file = statusLine.limitsFile
        var fromLine: PlanLimits?
        var lineError: UsageError?
        if let data = try? Data(contentsOf: file) {
            let asOf = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            do throws(UsageError) {
                fromLine = try ClaudeStatusLine.parseLimits(data, asOf: asOf, now: now)
            } catch {
                lineError = error
            }
        }
        if let limits = ClaudeStatusLine.merge(statusLine: fromLine, cache: usageCache.read(now: now)) {
            return .plan(limits)
        }
        throw lineError ?? UsageError.noData
    }
}
