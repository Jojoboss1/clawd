import Foundation
import Testing
@testable import ClawdUsage

@Suite("Claude plan limits from Claude Code's status line")
struct ClaudePlanProviderTests {
    static let now = TestDates.iso("2026-12-11T12:00:00Z")
    static let nowUnix = Int(now.timeIntervalSince1970)

    static func limitsJSON(fiveHour: Double = 23.5, fiveReset: Int = nowUnix + 3600,
                           sevenDay: Double = 41.2, sevenReset: Int = nowUnix + 3 * 86_400) -> Data {
        Data(#"{"five_hour":{"used_percentage":\#(fiveHour),"resets_at":\#(fiveReset)},"seven_day":{"used_percentage":\#(sevenDay),"resets_at":\#(sevenReset)}}"#.utf8)
    }

    /// A support folder with a quote in its name, to prove the script's shell quoting.
    static func bridge(_ temp: TempDir) -> ClaudeStatusLine {
        ClaudeStatusLine(settingsFile: temp.file("claude/settings.json"), supportDirectory: temp.url.appending(path: "Clawd's support"))
    }

    static func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "<missing>" }

    // MARK: Reading the saved limits

    @Test func parsesBothWindows() throws {
        let asOf = Self.now.addingTimeInterval(-300)
        let limits = try ClaudeStatusLine.parseLimits(Self.limitsJSON(), asOf: asOf, now: Self.now)
        #expect(limits.windows.map(\.id) == ["five_hour", "seven_day"])
        #expect(limits.windows.map(\.label) == ["5-hour", "Weekly"])
        #expect(limits.windows[0].usedPercent == 23.5)
        #expect(limits.windows[1].usedPercent == 41.2)
        #expect(limits.windows[0].resetsAt == Self.now.addingTimeInterval(3600))
        #expect(limits.windows[0].windowSeconds == 5 * 3600)
        #expect(limits.source == .claudeCode(asOf: asOf))
        #expect(limits.planName == nil)
    }

    @Test func windowPastItsResetCountsAsReset() throws {
        let data = Self.limitsJSON(fiveHour: 97, fiveReset: Self.nowUnix - 60)
        let limits = try ClaudeStatusLine.parseLimits(data, asOf: Self.now, now: Self.now)
        #expect(limits.windows[0].usedPercent == 0)
        #expect(limits.windows[0].resetsAt == nil)
        #expect(limits.windows[1].usedPercent == 41.2)
    }

    @Test func missingAndExtraWindows() throws {
        let data = Data(#"{"seven_day":{"used_percentage":10,"resets_at":\#(Self.nowUnix + 60)},"seven_day_design":{"used_percentage":5},"spend_limit":{"used_percentage":50}}"#.utf8)
        let limits = try ClaudeStatusLine.parseLimits(data, asOf: Self.now, now: Self.now)
        #expect(limits.windows.map(\.id) == ["seven_day", "seven_day_design"])
        #expect(limits.windows.map(\.label) == ["Weekly", "Weekly · Design"])
        #expect(try ClaudeStatusLine.parseLimits(Data("{}".utf8), asOf: Self.now, now: Self.now).windows.isEmpty)
    }

    @Test func junkIsADecodingError() {
        #expect(throws: UsageError.self) { try ClaudeStatusLine.parseLimits(Data("[1,2]".utf8), asOf: Self.now, now: Self.now) }
        #expect(throws: UsageError.self) { try ClaudeStatusLine.parseLimits(Data("not json".utf8), asOf: Self.now, now: Self.now) }
    }

    // MARK: Installing into Claude Code's settings

    @Test func installCreatesMissingSettings() throws {
        let temp = TempDir()
        let bridge = Self.bridge(temp)
        #expect(bridge.state() == .notInstalled)
        try bridge.install()
        #expect(bridge.state() == .installed)
        #expect(FileManager.default.fileExists(atPath: bridge.scriptFile.path))
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: bridge.settingsFile)) as? [String: Any]
        let statusLine = root?["statusLine"] as? [String: Any]
        #expect(statusLine?["type"] as? String == "command")
        #expect(statusLine?["command"] as? String == bridge.command)
        #expect(!FileManager.default.fileExists(atPath: bridge.backupFile.path))
    }

    @Test func installKeepsFormattingAndUninstallRestoresIt() throws {
        let temp = TempDir()
        let bridge = Self.bridge(temp)
        let original = """
        {
          "model": "opus",
          "enabledPlugins": {
            "a@b": true
          },
          "env": {"PATH_SUFFIX": "/x/y"}
        }

        """
        try FileManager.default.createDirectory(at: bridge.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(original.utf8).write(to: bridge.settingsFile)

        try bridge.install()
        let installed = Self.read(bridge.settingsFile)
        #expect(installed.hasPrefix("{\n  \"statusLine\": {\n    \"type\": \"command\",\n"))
        #expect(installed.hasSuffix("},\n  \"model\": \"opus\",\n  \"enabledPlugins\": {\n    \"a@b\": true\n  },\n  \"env\": {\"PATH_SUFFIX\": \"/x/y\"}\n}\n"))
        #expect(Self.read(bridge.backupFile) == original)

        try bridge.install() // again: nothing changes
        #expect(Self.read(bridge.settingsFile) == installed)

        try Data("{}".utf8).write(to: bridge.limitsFile)
        try bridge.uninstall()
        #expect(Self.read(bridge.settingsFile) == original)
        #expect(bridge.state() == .notInstalled)
        #expect(!FileManager.default.fileExists(atPath: bridge.scriptFile.path))
        #expect(!FileManager.default.fileExists(atPath: bridge.limitsFile.path))
    }

    @Test func installIntoMinifiedAndEmptySettings() throws {
        for (original, expectedKeys) in [(#"{"model":"opus"}"#, ["model", "statusLine"]), ("{}", ["statusLine"]), ("  {  }  ", ["statusLine"])] {
            let temp = TempDir()
            let bridge = Self.bridge(temp)
            try FileManager.default.createDirectory(at: bridge.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(original.utf8).write(to: bridge.settingsFile)
            try bridge.install()
            let root = try JSONSerialization.jsonObject(with: Data(contentsOf: bridge.settingsFile)) as? [String: Any]
            #expect(root.map { $0.keys.sorted() } == expectedKeys)
            #expect(bridge.state() == .installed)
            try bridge.uninstall()
            let after = try JSONSerialization.jsonObject(with: Data(contentsOf: bridge.settingsFile)) as? [String: Any]
            #expect(after.map { $0.keys.sorted() } == expectedKeys.filter { $0 != "statusLine" })
        }
    }

    @Test func leavesSomeoneElsesStatusLineAlone() throws {
        let temp = TempDir()
        let bridge = Self.bridge(temp)
        let original = #"{"statusLine":{"type":"command","command":"~/bin/my-status.sh"}}"#
        try FileManager.default.createDirectory(at: bridge.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(original.utf8).write(to: bridge.settingsFile)
        #expect(bridge.state() == .otherCommand)
        #expect(throws: ClaudeStatusLine.InstallError.otherStatusLine) { try bridge.install() }
        try bridge.uninstall()
        #expect(Self.read(bridge.settingsFile) == original)
        #expect(!FileManager.default.fileExists(atPath: bridge.scriptFile.path))
    }

    @Test func refusesSettingsThatArentJSON() throws {
        let temp = TempDir()
        let bridge = Self.bridge(temp)
        let original = "{ \"model\": \"opus\", // a comment\n}"
        try FileManager.default.createDirectory(at: bridge.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(original.utf8).write(to: bridge.settingsFile)
        #expect(throws: ClaudeStatusLine.InstallError.unreadableSettings) { try bridge.install() }
        #expect(Self.read(bridge.settingsFile) == original)
    }

    // MARK: The script, run for real

    @Test func scriptSavesOnlyTheLimitsAndPrintsNothing() throws {
        let temp = TempDir()
        let bridge = Self.bridge(temp)
        try bridge.install()
        let status = #"{"session_id":"s","cwd":"/tmp","model":{"id":"m"},"output_style":null,"cost":{"total_cost_usd":0.1},"rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":1765454400},"seven_day":{"used_percentage":40,"resets_at":1765800000}}}"#
        #expect(try Self.run(bridge, input: status) == "")
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: bridge.limitsFile)) as? [String: Any]
        #expect(saved.map { $0.keys.sorted() } == ["five_hour", "seven_day"])
        #expect((saved?["five_hour"] as? [String: Any])?["used_percentage"] as? Double == 12.5)

        // A status update without limits (before the first reply) keeps the last saved numbers.
        #expect(try Self.run(bridge, input: #"{"session_id":"s","model":{"id":"m"}}"#) == "")
        let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: bridge.limitsFile)) as? [String: Any]
        #expect(kept.map { $0.keys.sorted() } == ["five_hour", "seven_day"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: bridge.supportDirectory.path).filter { $0.hasSuffix(".tmp") }
        #expect(leftovers.isEmpty)
    }

    /// Runs the status line command the way Claude Code does (through a shell) and returns its output.
    static func run(_ bridge: ClaudeStatusLine, input: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", bridge.command]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    // MARK: Provider

    @Test func providerStates() async throws {
        let temp = TempDir()
        let bridge = Self.bridge(temp)
        let provider = ClaudePlanProvider(statusLine: bridge, usageCache: ClaudeUsageCache(file: temp.file("home/.claude.json")),
                                          clock: { Self.now })
        #expect(provider.id == .claudePlan)
        await #expect(throws: UsageError.notConfigured) { try await provider.fetch() }

        try bridge.install()
        await #expect(throws: UsageError.noData) { try await provider.fetch() }

        try Self.limitsJSON().write(to: bridge.limitsFile)
        let written = Self.now.addingTimeInterval(-90)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: bridge.limitsFile.path)
        let snapshot = try await provider.fetch()
        #expect(snapshot.planLimits?.windows.count == 2)
        #expect(snapshot.planLimits?.source == .claudeCode(asOf: written))

        // Claude Code's newer /usage copy wins where it has a number.
        try FileManager.default.createDirectory(at: temp.file("home"), withIntermediateDirectories: true)
        try Self.claudeJSON(fetched: Self.now.addingTimeInterval(-30)).write(to: temp.file("home/.claude.json"))
        let both = try #require(try await provider.fetch().planLimits)
        #expect(both.windows.first { $0.id == "seven_day" }?.usedPercent == 20.4)
        #expect(both.source == .claudeCode(asOf: Self.now.addingTimeInterval(-30)))

        // Only the cache: still works.
        try FileManager.default.removeItem(at: bridge.limitsFile)
        #expect(try await provider.fetch().planLimits?.windows.map(\.id) == ["five_hour", "seven_day", "seven_day_opus"])

        try bridge.uninstall()
        await #expect(throws: UsageError.notConfigured) { try await provider.fetch() }
    }

    // MARK: Claude Code's /usage copy

    /// Shaped like the real `~/.claude.json` (made-up numbers), with unrelated parts around it.
    static func claudeJSON(fetched: Date, session: String = #"{"kind":"session","group":"session","percent":0,"percent_precise":0,"resets_at":null,"is_active":false,"scope":null}"#) -> Data {
        let ms = Int(fetched.timeIntervalSince1970 * 1000)
        return Data(#"""
        {"numStartups":12,"projects":{"/x":{"allowedTools":[]}},"oauthAccount":{"organizationRateLimitTier":"t"},
         "cachedUsageUtilization":{"fetchedAtMs":\#(ms),"accountUuid":"u","utilization":{
           "five_hour":{"utilization":0,"utilization_precise":0,"resets_at":null},
           "seven_day":{"utilization":21,"utilization_precise":20.4,"resets_at":"2026-12-16T04:59:59.527394+00:00"},
           "seven_day_opus":null,"seven_day_sonnet":null,
           "limits":[\#(session),
             {"kind":"weekly_all","group":"weekly","percent":21,"percent_precise":20.4,"resets_at":"2026-12-16T04:59:59.527394+00:00","is_active":true,"scope":null},
             {"kind":"weekly_scoped","group":"weekly","percent":0,"percent_precise":0,"resets_at":"2026-12-16T05:00:00+00:00","is_active":false,"scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}},
             {"kind":"weekly_scoped","group":"weekly","percent":7,"percent_precise":6.5,"resets_at":"2026-12-16T05:00:00+00:00","is_active":true,"scope":{"model":{"id":null,"display_name":"Opus"},"surface":null}},
             {"kind":"something_new","percent":50}]}}}
        """#.utf8)
    }

    @Test func readsClaudeCodesUsageCopy() throws {
        let fetched = Self.now.addingTimeInterval(-120)
        let cache = try #require(ClaudeUsageCache.parse(Self.claudeJSON(fetched: fetched), now: Self.now))
        #expect(abs(cache.asOf.timeIntervalSince(fetched)) < 0.001)
        // The idle 5-hour window shows (at 0%); an idle per-model one doesn't; unknown kinds are skipped.
        #expect(cache.windows.map(\.id) == ["five_hour", "seven_day", "seven_day_opus"])
        #expect(cache.windows.map(\.label) == ["5-hour", "Weekly", "Weekly · Opus"])
        #expect(cache.windows[0].usedPercent == 0)
        #expect(cache.windows[0].resetsAt == nil)
        #expect(cache.windows[1].usedPercent == 20.4)
        #expect(cache.windows[1].resetsAt == TestDates.iso("2026-12-16T04:59:59Z").addingTimeInterval(0.527394))
        #expect(cache.windows[2].usedPercent == 6.5)

        let active = #"{"kind":"session","percent":12,"percent_precise":12.5,"resets_at":"2026-12-11T14:00:00+00:00","is_active":true}"#
        let running = try #require(ClaudeUsageCache.parse(Self.claudeJSON(fetched: fetched, session: active), now: Self.now))
        #expect(running.windows[0].usedPercent == 12.5)
        #expect(running.windows[0].resetsAt == TestDates.iso("2026-12-11T14:00:00Z"))

        #expect(ClaudeUsageCache.parse(Data(#"{"numStartups":1}"#.utf8), now: Self.now) == nil)
        #expect(ClaudeUsageCache.parse(Data("nope".utf8), now: Self.now) == nil)
    }

    @Test func fiveHourAlwaysShowsAndNewerNumbersWin() throws {
        // Claude Code's status line leaves the 5-hour window out while it isn't running.
        let weeklyOnly = Data(#"{"seven_day":{"used_percentage":18,"resets_at":\#(Self.nowUnix + 86_400)}}"#.utf8)
        let line = try ClaudeStatusLine.parseLimits(weeklyOnly, asOf: Self.now.addingTimeInterval(-600), now: Self.now)
        let alone = try #require(ClaudeStatusLine.merge(statusLine: line, cache: nil))
        #expect(alone.windows.map(\.id) == ["five_hour", "seven_day"])
        #expect(alone.windows[0].usedPercent == 0)
        #expect(alone.windows[0].resetsAt == nil)

        // The /usage copy is newer here, so its weekly number wins.
        let cache = try #require(ClaudeUsageCache.parse(Self.claudeJSON(fetched: Self.now.addingTimeInterval(-60)), now: Self.now))
        let merged = try #require(ClaudeStatusLine.merge(statusLine: line, cache: cache))
        #expect(merged.windows.map(\.id) == ["five_hour", "seven_day", "seven_day_opus"])
        #expect(merged.windows[1].usedPercent == 20.4)
        #expect(merged.source == .claudeCode(asOf: Self.now.addingTimeInterval(-60)))

        // A status line written after it wins instead, but the cache still fills in what it lacks.
        let fresh = try ClaudeStatusLine.parseLimits(Self.limitsJSON(), asOf: Self.now, now: Self.now)
        let newer = try #require(ClaudeStatusLine.merge(statusLine: fresh, cache: cache))
        #expect(newer.windows.map(\.usedPercent) == [23.5, 41.2, 6.5])
        #expect(newer.source == .claudeCode(asOf: Self.now))

        #expect(ClaudeStatusLine.merge(statusLine: nil, cache: nil) == nil)
    }
}

