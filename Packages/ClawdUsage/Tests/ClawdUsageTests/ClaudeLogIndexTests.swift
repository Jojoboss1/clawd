import Foundation
import Testing
@testable import ClawdUsage

@Suite("ClaudeLogIndex")
struct ClaudeLogIndexTests {
    static let now = TestDates.iso("2026-12-11T12:00:00Z")
    let utc = TestDates.calendar("UTC")

    func makeIndex(_ temp: TempDir) -> ClaudeLogIndex {
        ClaudeLogIndex(roots: [temp.file("projects")], cacheURL: temp.file("cache/index.json"))
    }

    @Test func fixtureFileIsParsedDedupedAndPriced() async throws {
        let temp = TempDir()
        try temp.write("projects/-tmp-synthetic/sess-fixture.jsonl", try Fixtures.text("claude_session.jsonl"))
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 2)
        #expect(await index.modelIDs == ["claude-haiku-4-5-20251001", "claude-opus-5-5"])

        let report = await index.report(pricing: .bundled, now: Self.now, calendar: utc)
        // opus-5-5: 3*4 + 1000(1h)*4*2 + 20000*4*0.05 + 400*20 = 20012 → 0.020012
        // haiku-4-5 (dated, us): (100*1 + 50*5) * 1.1 = 385 → 0.000385, + 2 web searches 0.02
        #expect(report.today == .d("0.040397"))
        #expect(report.tokensToday == 21_403 + 150)
        #expect(report.isEstimate)
        #expect(!report.usesUTCDays)
        #expect(report.unpricedModels.isEmpty)
        #expect(report.byModel.map(\.model) == ["claude-haiku-4-5-20251001", "claude-opus-5-5"])
        #expect(report.dataAsOf == Self.now)
    }

    @Test func multiBlockLinesOfOneResponseCountOnce() async throws {
        let temp = TempDir()
        let lines = [5, 50, 400].map {
            claudeLine(id: "msg_A", requestId: "req_A", timestamp: "2026-12-11T10:00:0\($0 % 9)Z", input: 10, output: $0, cacheRead: 1000)
        }
        try temp.write("projects/p/s.jsonl", lines.joined(separator: "\n") + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 1)
        let report = await index.report(pricing: .bundled, now: Self.now, calendar: utc)
        // max output (400) is kept: 10 + 400 + 1000
        #expect(report.tokensToday == 1410)
    }

    @Test func sameMessageInTwoFilesIsDedupedGlobally() async throws {
        let temp = TempDir()
        let shared = claudeLine(id: "msg_S", requestId: "req_S", timestamp: "2026-12-11T09:00:00Z")
        try temp.write("projects/p/original.jsonl", shared + "\n")
        try temp.write("projects/p/resumed.jsonl", shared + "\n" + claudeLine(id: "msg_T", requestId: "req_T", timestamp: "2026-12-11T09:05:00Z") + "\n")
        try temp.write("projects/p/original/subagents/agent-x.jsonl", shared + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 2)
    }

    @Test func fallbackKeyWithoutRequestId() async throws {
        let temp = TempDir()
        let a = claudeLine(id: "msg_N", requestId: nil, session: "s1", timestamp: "2026-12-11T09:00:00Z", output: 1)
        let b = claudeLine(id: "msg_N", requestId: nil, session: "s1", timestamp: "2026-12-11T09:00:01Z", output: 9)
        let c = claudeLine(id: "msg_N", requestId: nil, session: "s2", timestamp: "2026-12-11T09:00:01Z", output: 9)
        try temp.write("projects/p/s.jsonl", [a, b, c].joined(separator: "\n") + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 2)
    }

    @Test func syntheticAndNonAssistantLinesAreSkipped() async throws {
        let temp = TempDir()
        let lines = [
            userLine(timestamp: "2026-12-11T09:00:00Z"),
            claudeLine(id: "msg_syn", model: "<synthetic>", timestamp: "2026-12-11T09:00:01Z"),
            #"{"type":"assistant","timestamp":"2026-12-11T09:00:02Z","message":{"id":"msg_nousage","model":"claude-opus-5-5","content":[]}}"#,
            "not json at all \"assistant\" \"usage\"",
            claudeLine(id: "msg_ok", timestamp: "2026-12-11T09:00:03Z"),
        ]
        try temp.write("projects/p/s.jsonl", lines.joined(separator: "\n") + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 1)
        #expect(await index.modelIDs == ["claude-sonnet-4-6"])
    }

    @Test func partialTrailingLineIsCompletedOnAppend() async throws {
        let temp = TempDir()
        let first = claudeLine(id: "msg_1", timestamp: "2026-12-11T09:00:00Z")
        let second = claudeLine(id: "msg_2", requestId: "req_2", timestamp: "2026-12-11T09:01:00Z")
        let cut = second.index(second.startIndex, offsetBy: 40)
        try temp.write("projects/p/s.jsonl", first + "\n" + second[..<cut])
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 1)

        try temp.append("projects/p/s.jsonl", String(second[cut...]) + "\n")
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 2)
        let stats = await index.lastScan
        #expect(stats.filesRead == 1)
        // Only the appended tail (plus the pending partial line) was read, not the first line again.
        #expect(stats.bytesRead == Int64(second.utf8.count + 1))
    }

    @Test func unchangedFilesAreNotReread() async throws {
        let temp = TempDir()
        try temp.write("projects/p/s.jsonl", claudeLine(id: "msg_1", timestamp: "2026-12-11T09:00:00Z") + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        await index.refresh(now: Self.now)
        #expect(await index.lastScan.filesRead == 0)
        #expect(await index.lastScan.filesSeen == 1)
    }

    @Test func truncationTriggersRescan() async throws {
        let temp = TempDir()
        let long = (1...3).map { claudeLine(id: "msg_\($0)", requestId: "r\($0)", timestamp: "2026-12-11T09:0\($0):00Z") }
        try temp.write("projects/p/s.jsonl", long.joined(separator: "\n") + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 3)

        // Rewritten shorter (same path): must be read from the start.
        let path = temp.file("projects/p/s.jsonl")
        let handle = try FileHandle(forWritingTo: path)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data((claudeLine(id: "msg_new", requestId: "rn", timestamp: "2026-12-11T10:00:00Z") + "\n").utf8))
        try handle.close()
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 4)
    }

    @Test func inodeChangeTriggersRescan() async throws {
        let temp = TempDir()
        let a = claudeLine(id: "msg_a", requestId: "ra", timestamp: "2026-12-11T09:00:00Z")
        try temp.write("projects/p/s.jsonl", a + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 1)

        // Replaced by a NEW file (different inode) that is larger: new content sits before the old offset.
        let path = temp.file("projects/p/s.jsonl")
        let replacement = temp.file("replacement.jsonl")
        let b = claudeLine(id: "msg_b", requestId: "rb", timestamp: "2026-12-11T09:30:00Z", text: "longer synthetic text body here")
        try Data((b + "\n" + a + "\n").utf8).write(to: replacement)
        try FileManager.default.removeItem(at: path)
        try FileManager.default.moveItem(at: replacement, to: path)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 2)
    }

    @Test func persistedCacheAvoidsRereading() async throws {
        let temp = TempDir()
        try temp.write("projects/p/s.jsonl", claudeLine(id: "msg_1", timestamp: "2026-12-11T09:00:00Z") + "\n")
        let first = makeIndex(temp)
        await first.refresh(now: Self.now)
        #expect(FileManager.default.fileExists(atPath: temp.file("cache/index.json").path))

        let second = makeIndex(temp)
        #expect(await second.recordCount == 0) // nothing loaded before the first refresh
        await second.refresh(now: Self.now)
        #expect(await second.recordCount == 1)
        #expect(await second.lastScan.filesRead == 0)
        let r1 = await first.report(pricing: .bundled, now: Self.now, calendar: utc)
        let r2 = await second.report(pricing: .bundled, now: Self.now, calendar: utc)
        #expect(r1 == r2)
    }

    @Test func recordsOlderThanRetentionAreDropped() async throws {
        let temp = TempDir()
        let old = claudeLine(id: "msg_old", requestId: "ro", timestamp: "2026-10-01T09:00:00Z")
        let recent = claudeLine(id: "msg_new", requestId: "rn", timestamp: "2026-12-01T09:00:00Z")
        try temp.write("projects/p/s.jsonl", old + "\n" + recent + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        #expect(await index.recordCount == 1)
        // 62 days later the recent one ages out too.
        await index.refresh(now: TestDates.iso("2027-02-05T00:00:00Z"))
        #expect(await index.recordCount == 0)
    }

    @Test func cacheCreationWithoutBreakdownCountsAs5m() async throws {
        let temp = TempDir()
        let line = claudeLine(id: "msg_c", timestamp: "2026-12-11T09:00:00Z", input: 0, output: 0, cacheCreation: 1_000_000)
        try temp.write("projects/p/s.jsonl", line + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        let report = await index.report(pricing: .bundled, now: Self.now, calendar: utc)
        // sonnet-4-6 $3 * 1.25
        #expect(report.today == .d("3.75"))
    }

    @Test func reportUsesLocalCalendarDaysAndZeroFills() async throws {
        let temp = TempDir()
        let lines = [
            // 2026-12-10 23:30 in Los Angeles
            claudeLine(id: "m1", requestId: "r1", model: "claude-sonnet-4-6", timestamp: "2026-12-11T07:30:00Z", input: 1_000_000, output: 0),
            // 2026-12-11 00:30 in Los Angeles
            claudeLine(id: "m2", requestId: "r2", model: "claude-opus-5-5", timestamp: "2026-12-11T08:30:00Z", input: 1_000_000, output: 0),
            // unknown model: tokens count, no price
            claudeLine(id: "m3", requestId: "r3", model: "claude-unknown-9", timestamp: "2026-12-11T09:00:00Z", input: 5, output: 5),
            // 2026-11-30 (previous month, inside the 30-day window)
            claudeLine(id: "m4", requestId: "r4", model: "claude-sonnet-4-6", timestamp: "2026-11-30T20:00:00Z", input: 2_000_000, output: 0),
        ]
        try temp.write("projects/p/s.jsonl", lines.joined(separator: "\n") + "\n")
        let index = makeIndex(temp)
        await index.refresh(now: Self.now)
        let la = TestDates.calendar("America/Los_Angeles")
        let report = await index.report(pricing: .bundled, now: Self.now, calendar: la)

        #expect(report.today == 4)
        #expect(report.tokensToday == 1_000_010)
        #expect(report.last7Days == 7)
        #expect(report.monthToDate == 7)
        #expect(report.tokensMonth == 2_000_010)
        #expect(report.daily.count == 30)
        #expect(report.daily.last?.day == la.startOfDay(for: Self.now))
        #expect(report.daily.first?.day == la.date(byAdding: .day, value: -29, to: la.startOfDay(for: Self.now)))
        #expect(report.daily.last?.amount == 4)
        #expect(report.daily[report.daily.count - 2].amount == 3)
        #expect(report.daily.filter { $0.amount == 0 }.count == 27)
        #expect(report.daily.map(\.amount).reduce(0, +) == 13)
        #expect(report.byModel.map(\.model) == ["claude-opus-5-5", "claude-sonnet-4-6", "claude-unknown-9"])
        #expect(report.byModel.map(\.amount) == [4, 3, 0])
        #expect(report.unpricedModels == ["claude-unknown-9"])
    }

    @Test func progressIsNilWhenIdleAndEmptyRootsAreHarmless() async throws {
        let temp = TempDir()
        let index = ClaudeLogIndex(roots: [temp.file("missing")], cacheURL: temp.file("c.json"))
        #expect(await index.progress == nil)
        await index.refresh(now: Self.now)
        #expect(await index.progress == nil)
        #expect(await index.recordCount == 0)
        let report = await index.report(pricing: .bundled, now: Self.now, calendar: utc)
        #expect(report.daily.count == 30 && report.monthToDate == 0)
    }

    @Test func concurrentRefreshesShareOneScan() async throws {
        let temp = TempDir()
        try temp.write("projects/p/s.jsonl", claudeLine(id: "msg_1", timestamp: "2026-12-11T09:00:00Z") + "\n")
        let index = makeIndex(temp)
        async let a: Void = index.refresh(now: Self.now)
        async let b: Void = index.refresh(now: Self.now)
        _ = await (a, b)
        #expect(await index.recordCount == 1)
    }

    @Test func costProviderNeedsRoots() async throws {
        let temp = TempDir()
        let provider = ClaudeCodeCostProvider(index: ClaudeLogIndex(roots: [], cacheURL: temp.file("c.json")), pricing: .bundled)
        #expect(provider.id == .claudeCode)
        await #expect(throws: UsageError.notConfigured) { try await provider.fetch() }

        try temp.write("projects/p/s.jsonl", claudeLine(id: "msg_1", timestamp: ISODates.rfc3339(Date())) + "\n")
        let real = ClaudeCodeCostProvider(index: makeIndex(temp), pricing: .bundled)
        let snapshot = try await real.fetch()
        #expect(snapshot.spendReport?.tokensToday == 30)
    }
}
