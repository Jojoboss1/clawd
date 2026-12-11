import Foundation
import Testing
@testable import ClawdUsage

/// Read-only benchmark against the real `~/.claude/projects` logs. Disabled unless `CLAWD_BENCH=1`.
/// Prints only counts and timings (never log content).
@Suite("Benchmark (real logs, CLAWD_BENCH=1)")
struct BenchmarkTests {
    static let enabled = ProcessInfo.processInfo.environment["CLAWD_BENCH"] == "1"

    @Test(.enabled(if: BenchmarkTests.enabled))
    func fullScanOfRealClaudeLogs() async throws {
        let temp = TempDir()
        let roots = ClaudeLogIndex.defaultRoots
        try #require(!roots.isEmpty)
        let index = ClaudeLogIndex(roots: roots, cacheURL: temp.file("index.json"))

        let clock = ContinuousClock()
        let first = await clock.measure { await index.refresh() }
        let stats = await index.lastScan
        let messages = await index.recordCount
        let models = await index.modelIDs
        let report = await index.report(pricing: .bundled, now: Date(), calendar: .current)

        let second = await clock.measure { await index.refresh() }

        let reloaded = ClaudeLogIndex(roots: roots, cacheURL: temp.file("index.json"))
        let warm = await clock.measure { await reloaded.refresh() }
        let reloadedCount = await reloaded.recordCount

        let cacheBytes = (try? FileManager.default.attributesOfItem(atPath: temp.file("index.json").path)[.size] as? Int) ?? 0
        print("BENCH full-scan: \(first) | files=\(stats.filesSeen) read=\(stats.filesRead) bytes=\(stats.bytesRead) decodedLines=\(stats.linesDecoded)")
        print("BENCH deduped messages (62d)=\(messages) models=\(models.count) unpricedModels=\(report.unpricedModels.count) byModelMTD=\(report.byModel.count) mtdCost=\(report.monthToDate)")
        print("BENCH incremental refresh: \(second) | warm start from cache: \(warm) reloadedMessages=\(reloadedCount) cacheBytes=\(cacheBytes)")
        #expect(reloadedCount == messages)
        _ = try #require(Optional(report))
    }

    @Test(.enabled(if: BenchmarkTests.enabled))
    func codexLocalLogs() async throws {
        let home = CodexPlanProvider.defaultCodexHome
        let provider = CodexLocalUsageProvider(codexHome: home, pricing: .bundled)
        let clock = ContinuousClock()
        var snapshot: Snapshot?
        let elapsed = try await clock.measure { snapshot = try await provider.fetch() }
        let report = try #require(snapshot?.spendReport)
        let sample = CodexRollout.latestRateLimits(sessionsDir: CodexPaths.sessions(home))
        print("BENCH codex local: \(elapsed) | models=\(report.byModel.count) unpriced=\(report.unpricedModels.count) tokensMonth>0=\(report.tokensMonth > 0) rateLimitSample=\(sample != nil)")
    }
}
