import Foundation
import Testing
@testable import ClawdUsage

@Suite("Codex")
struct CodexTests {
    static let now = TestDates.iso("2026-12-11T12:00:00Z")

    /// A synthetic ~/.codex with the rollout fixture and (optionally) auth/config.
    func makeHome(_ temp: TempDir, tokenExpiry: Date? = nil, accountID: String? = "acct-synthetic", config: String? = nil, rollout: Bool = true) throws -> URL {
        let home = temp.file("codex")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        if rollout {
            try temp.write("codex/sessions/2026/12/10/rollout-2026-12-10T09-00-00-00000000-0000-0000-0000-00000000c0de.jsonl",
                           try Fixtures.text("codex_rollout.jsonl"))
        }
        if let tokenExpiry {
            let token = makeJWT(["exp": Int(tokenExpiry.timeIntervalSince1970), "https://api.openai.com/auth": ["chatgpt_plan_type": "plus"]])
            var tokens: [String: Any] = ["id_token": "id-synthetic", "access_token": token, "refresh_token": "refresh-synthetic"]
            if let accountID { tokens["account_id"] = accountID }
            let auth: [String: Any] = ["auth_mode": "chatgpt", "OPENAI_API_KEY": NSNull(), "tokens": tokens, "last_refresh": "2026-12-10T08:00:00Z"]
            try JSONSerialization.data(withJSONObject: auth).write(to: home.appending(path: "auth.json"))
        }
        if let config { try temp.write("codex/config.toml", config) }
        return home
    }

    // MARK: Rollout parsing

    @Test func tokenDeltasPerFileWithModelsFromTurnContext() throws {
        let events = CodexRollout.tokenEvents(in: Fixtures.url("codex_rollout.jsonl"))
        #expect(events.count == 2)
        #expect(events[0] == CodexUsageEvent(date: TestDates.iso("2026-12-10T09:00:05Z"), model: "gpt-6.2-astra",
                                             inputTokens: 1000, cachedInputTokens: 200, outputTokens: 100, reasoningOutputTokens: 40, totalTokens: 1100))
        #expect(events[1] == CodexUsageEvent(date: TestDates.iso("2026-12-10T09:06:00Z"), model: "gpt-6.1-terra",
                                             inputTokens: 500, cachedInputTokens: 100, outputTokens: 150, reasoningOutputTokens: 20, totalTokens: 650))
    }

    @Test func counterResetCountsNewTotal() throws {
        let temp = TempDir()
        func tc(_ ts: String, _ input: Int, _ output: Int) -> String {
            #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"cached_input_tokens":0,"output_tokens":\#(output),"reasoning_output_tokens":0,"total_tokens":\#(input + output)}},"rate_limits":null}}"#
        }
        let url = try temp.write("r.jsonl", [tc("2026-12-10T10:00:00Z", 100, 10), tc("2026-12-10T10:01:00Z", 300, 30), tc("2026-12-10T10:02:00Z", 50, 5)].joined(separator: "\n") + "\n")
        let events = CodexRollout.tokenEvents(in: url)
        #expect(events.map(\.totalTokens) == [110, 220, 55])
        #expect(events.allSatisfy { $0.model == "unknown" })
    }

    @Test func latestRateLimitsReadBackwards() throws {
        let sample = try #require(CodexRollout.latestRateLimits(in: Fixtures.url("codex_rollout.jsonl")))
        #expect(sample.asOf == TestDates.iso("2026-12-10T09:06:00Z"))
        #expect(sample.rateLimits["primary"]?["used_percent"]?.double == 15)
    }

    @Test func logSnapshotMapping() throws {
        let sample = try #require(CodexRollout.latestRateLimits(in: Fixtures.url("codex_rollout.jsonl")))
        let limits = CodexRollout.planLimits(from: sample.rateLimits, reference: sample.asOf, now: Self.now, source: .logSnapshot(asOf: sample.asOf))
        #expect(limits.planName == "Plus")
        #expect(limits.source == .logSnapshot(asOf: TestDates.iso("2026-12-10T09:06:00Z")))
        #expect(limits.note == "ChatGPT chat message caps aren't available via any API.")
        #expect(limits.credits == Credits(hasCredits: false, unlimited: false, balance: "0"))
        // Primary reset (2026-12-10T13:00Z) is in the past → 0% used.
        #expect(limits.windows == [
            LimitWindow(id: "codex_300m", label: "5-hour", usedPercent: 0, resetsAt: nil, windowSeconds: 18_000),
            LimitWindow(id: "codex_10080m", label: "Weekly", usedPercent: 18, resetsAt: TestDates.iso("2026-12-15T00:00:00Z"), windowSeconds: 604_800),
        ])
    }

    @Test func windowsAreLabelledByLengthNotPosition() throws {
        let json = try JSONValue.decode(Data(#"{"primary":{"used_percent":50,"window_minutes":10080},"secondary":{"used_percent":5,"window_minutes":300}}"#.utf8))
        let limits = CodexRollout.planLimits(from: json, reference: Self.now, now: Self.now, source: .live)
        #expect(limits.windows.map(\.label) == ["5-hour", "Weekly"])
        #expect(limits.windows.map(\.usedPercent) == [5, 50])
    }

    @Test(arguments: [(300, "5-hour"), (10_080, "Weekly"), (43_200, "Monthly"), (120, "2-hour"), (60, "1-hour"), (2880, "2-day"), (1440, "1-day"), (45, "45-min")])
    func windowLabels(minutes: Int, label: String) {
        #expect(CodexRollout.label(minutes: minutes) == label)
    }

    // MARK: wham/usage decoding

    @Test func decodesFullWhamResponse() throws {
        let json = try JSONValue.decode(try Fixtures.data("wham_full.json"))
        let limits = CodexRollout.planLimits(from: json, reference: Self.now, now: Self.now, source: .live)
        #expect(limits.planName == "Plus")
        #expect(limits.source == .live)
        #expect(limits.windows == [
            LimitWindow(id: "codex_300m", label: "5-hour", usedPercent: 15, resetsAt: Date(timeIntervalSince1970: 1_797_001_200), windowSeconds: 18_000),
            LimitWindow(id: "codex_10080m", label: "Weekly", usedPercent: 42.5, resetsAt: Date(timeIntervalSince1970: 1_797_292_800), windowSeconds: 604_800),
        ])
        #expect(limits.credits == Credits(hasCredits: true, unlimited: false, balance: "12.50"))
    }

    @Test func decodesEmptyWhamResponse() throws {
        let limits = CodexRollout.planLimits(from: try JSONValue.decode(try Fixtures.data("wham_empty.json")), reference: Self.now, now: Self.now, source: .live)
        #expect(limits.windows.isEmpty)
        #expect(limits.planName == nil)
        #expect(limits.credits == nil)
    }

    @Test func decodesCamelCaseWhamResponse() throws {
        let limits = CodexRollout.planLimits(from: try JSONValue.decode(try Fixtures.data("wham_camel.json")), reference: Self.now, now: Self.now, source: .live)
        #expect(limits.planName == "Pro")
        #expect(limits.windows == [
            LimitWindow(id: "codex_300m", label: "5-hour", usedPercent: 3, resetsAt: Self.now.addingTimeInterval(600), windowSeconds: 18_000),
            LimitWindow(id: "codex_43200m", label: "Monthly", usedPercent: 9.5, resetsAt: Date(timeIntervalSince1970: 1_797_552_000), windowSeconds: 2_592_000),
        ])
        #expect(limits.credits == Credits(hasCredits: false, unlimited: true, balance: "0"))
    }

    // MARK: Plan provider

    @Test func liveRequestIsExact() async throws {
        let temp = TempDir()
        let home = try makeHome(temp, tokenExpiry: Self.now.addingTimeInterval(3600))
        let http = MockHTTPClient(reply: .init(status: 200, body: try Fixtures.data("wham_full.json")))
        let provider = CodexPlanProvider(codexHome: home, http: http, clock: { Self.now })
        let limits = try #require(try await provider.fetch().planLimits)
        #expect(limits.source == .live)
        #expect(limits.windows.count == 2)

        let request = try #require(http.requests.first)
        #expect(request.url?.absoluteString == "https://chatgpt.com/backend-api/wham/usage")
        #expect(request.httpMethod == "GET")
        let auth = try #require(request.value(forHTTPHeaderField: "Authorization"))
        #expect(auth.hasPrefix("Bearer ") && auth.split(separator: ".").count == 3)
        #expect(request.value(forHTTPHeaderField: "ChatGPT-Account-Id") == "acct-synthetic")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Clawd/1.0")
        #expect(provider.id == .codexPlan)
    }

    @Test(arguments: [
        ("chatgpt_base_url = \"https://example.test/backend-api/\"\n[profiles.x]\nchatgpt_base_url = \"https://wrong.test\"\n", "https://example.test/backend-api/wham/usage"),
        ("model = \"gpt\"\nchatgpt_base_url = 'https://proxy.test/codex' # comment\n", "https://proxy.test/codex/api/codex/usage"),
        ("chatgpt_base_url = \"https://chatgpt.com\"\n", "https://chatgpt.com/backend-api/wham/usage"),
        ("[section]\nchatgpt_base_url = \"https://ignored.test\"\n", "https://chatgpt.com/backend-api/wham/usage"),
    ])
    func respectsChatGPTBaseURL(config: String, expectedURL: String) async throws {
        let temp = TempDir()
        let home = try makeHome(temp, tokenExpiry: Self.now.addingTimeInterval(3600), config: config)
        let http = MockHTTPClient(reply: .init(status: 200, body: try Fixtures.data("wham_full.json")))
        _ = try await CodexPlanProvider(codexHome: home, http: http, clock: { Self.now }).fetch()
        #expect(http.requests.first?.url?.absoluteString == expectedURL)
    }

    @Test func expiredTokenSkipsLiveCallAndUsesLogSnapshot() async throws {
        let temp = TempDir()
        let home = try makeHome(temp, tokenExpiry: Self.now.addingTimeInterval(-60))
        let http = MockHTTPClient(reply: .init(status: 200, body: try Fixtures.data("wham_full.json")))
        let limits = try #require(try await CodexPlanProvider(codexHome: home, http: http, clock: { Self.now }).fetch().planLimits)
        #expect(http.requests.isEmpty)
        #expect(limits.source == .logSnapshot(asOf: TestDates.iso("2026-12-10T09:06:00Z")))
        #expect(limits.windows.last?.usedPercent == 18)
    }

    @Test func liveFailureFallsBackToLogs() async throws {
        let temp = TempDir()
        let home = try makeHome(temp, tokenExpiry: Self.now.addingTimeInterval(3600))
        let http = MockHTTPClient(reply: .init(status: 500, json: "{}"))
        let limits = try #require(try await CodexPlanProvider(codexHome: home, http: http, clock: { Self.now }).fetch().planLimits)
        #expect(http.requests.count == 1)
        #expect(limits.source == .logSnapshot(asOf: TestDates.iso("2026-12-10T09:06:00Z")))
    }

    @Test func emptyLiveResponseFallsBackToLogs() async throws {
        let temp = TempDir()
        let home = try makeHome(temp, tokenExpiry: Self.now.addingTimeInterval(3600))
        let http = MockHTTPClient(reply: .init(status: 200, body: try Fixtures.data("wham_empty.json")))
        let limits = try #require(try await CodexPlanProvider(codexHome: home, http: http, clock: { Self.now }).fetch().planLimits)
        #expect(limits.source != .live)
    }

    @Test func liveErrorIsThrownWithoutLogs() async throws {
        let temp = TempDir()
        let home = try makeHome(temp, tokenExpiry: Self.now.addingTimeInterval(3600), rollout: false)
        let http = MockHTTPClient(reply: .init(status: 401, json: "{}"))
        await #expect(throws: UsageError.unauthorized) { try await CodexPlanProvider(codexHome: home, http: http, clock: { Self.now }).fetch() }
    }

    @Test func accountIdFallsBackToJWTClaim() async throws {
        let temp = TempDir()
        let home = temp.file("codex")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let token = makeJWT(["exp": Int(Self.now.timeIntervalSince1970) + 600, "https://api.openai.com/auth": ["chatgpt_account_id": "acct-from-claim"]])
        try Data(#"{"auth_mode":"chatgpt","tokens":{"access_token":"\#(token)"}}"#.utf8).write(to: home.appending(path: "auth.json"))
        let http = MockHTTPClient(reply: .init(status: 200, body: try Fixtures.data("wham_full.json")))
        _ = try await CodexPlanProvider(codexHome: home, http: http, clock: { Self.now }).fetch()
        #expect(http.requests.first?.value(forHTTPHeaderField: "ChatGPT-Account-Id") == "acct-from-claim")
    }

    @Test func missingCodexHomeIsNotConfigured() async throws {
        let temp = TempDir()
        let provider = CodexPlanProvider(codexHome: temp.file("nope"), http: MockHTTPClient(reply: .init(json: "{}")))
        await #expect(throws: UsageError.notConfigured) { try await provider.fetch() }
        let noAuth = try makeHome(temp, rollout: false)
        await #expect(throws: UsageError.notConfigured) { try await CodexPlanProvider(codexHome: noAuth, http: MockHTTPClient(reply: .init(json: "{}"))).fetch() }
    }

    // MARK: Local usage provider

    @Test func localUsageAggregatesTokensAndListsUnpricedModels() async throws {
        let temp = TempDir()
        let home = try makeHome(temp)
        let provider = CodexLocalUsageProvider(codexHome: home, pricing: .bundled, clock: { Self.now })
        let report = try await provider.report(calendar: TestDates.calendar("UTC"))
        #expect(report.tokensToday == 0)
        #expect(report.tokensMonth == 1750)
        #expect(report.monthToDate == 0)
        #expect(report.isEstimate)
        #expect(report.unpricedModels == ["gpt-6.1-terra", "gpt-6.2-astra"])
        #expect(report.byModel.map(\.model) == ["gpt-6.2-astra", "gpt-6.1-terra"])
        #expect(report.byModel.map(\.tokens) == [1100, 650])
        #expect(report.daily.count == 30)
        #expect(report.daily[28].tokens == 1750)
        #expect(provider.id == .codexLocal)

        // Second fetch hits the per-file cache and yields the same report.
        #expect(try await provider.report(calendar: TestDates.calendar("UTC")) == report)
    }

    @Test func localUsageUsesPricesWhenAvailable() async throws {
        let temp = TempDir()
        let home = try makeHome(temp)
        let pricing = PricingTable.bundled.merging([.init(prefix: "gpt-6.2", input: 2, output: 8, cacheReadMultiplier: .d("0.1"))])
        let report = try await CodexLocalUsageProvider(codexHome: home, pricing: pricing, clock: { Self.now }).report(calendar: TestDates.calendar("UTC"))
        // 800*2 + 200*2*0.1 + 100*8 = 2440 → $0.00244
        #expect(report.monthToDate == .d("0.00244"))
        #expect(report.unpricedModels == ["gpt-6.1-terra"])
    }

    @Test func localUsageWithoutSessionsIsNotConfigured() async throws {
        let temp = TempDir()
        let provider = CodexLocalUsageProvider(codexHome: temp.file("codex"), pricing: .bundled)
        await #expect(throws: UsageError.notConfigured) { try await provider.fetch() }
    }
}
