import Foundation
import Testing
@testable import ClawdUsage

@Suite("Admin API spend")
struct AdminTests {
    static let now = TestDates.iso("2026-12-11T12:00:00Z")
    static let anthropicKey = "sk-ant-admin01-SYNTHETICsyntheticSYNTHETIC0000abcd"
    static let openAIKey = "sk-admin-SYNTHETICsyntheticSYNTHETIC0000wxyz"

    func store(anthropic: String? = anthropicKey, openai: String? = openAIKey) -> AdminKeyStore {
        let keychain = MockKeychain()
        if let anthropic { keychain.set(Data(anthropic.utf8), service: "app.clawd.desktop.admin-keys", account: "anthropic") }
        if let openai { keychain.set(Data(openai.utf8), service: "app.clawd.desktop.admin-keys", account: "openai") }
        return AdminKeyStore(keychain: keychain)
    }

    func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: AdminKeyStore

    @Test func keyStoreRoundTrip() throws {
        let keychain = MockKeychain()
        let keys = AdminKeyStore(keychain: keychain)
        #expect(keys.service == "app.clawd.desktop.admin-keys")
        #expect(try keys.key(for: .anthropic) == nil)
        try keys.setKey("  \(Self.anthropicKey)\n", for: .anthropic)
        #expect(try keys.key(for: .anthropic) == Self.anthropicKey)
        #expect(keychain.items.keys.sorted() == ["app.clawd.desktop.admin-keys|anthropic"])
        try keys.setKey(Self.openAIKey, for: .openai)
        try keys.removeKey(for: .anthropic)
        #expect(try keys.key(for: .anthropic) == nil)
        #expect(try keys.key(for: .openai) == Self.openAIKey)
        try keys.setKey("   ", for: .openai)
        #expect(try keys.key(for: .openai) == nil)
    }

    @Test func keyStoreMapsKeychainErrors() {
        let keychain = MockKeychain()
        keychain.failNonInteractive(with: .interactionRequired)
        #expect(throws: UsageError.keychainApprovalNeeded) { try AdminKeyStore(keychain: keychain).key(for: .openai) }
    }

    @Test(arguments: [
        ("sk-ant-admin01-abcdefghijklmnopqrstuvwxyz0123456789abcd", "sk-ant-admin01-••••abcd"),
        ("sk-admin-abcdefghijklmnopqrstuvwxyzWXYZ", "sk-admin-••••WXYZ"),
        ("sk-ant-api03-abcdefghijklmnop1234", "sk-ant-api03-••••1234"),
        ("short", "••••"),
        ("plainkeywithoutdashes123456789", "••••6789"),
        ("  sk-admin-abcdefghijklmnop9876  ", "sk-admin-••••9876"),
    ])
    func masking(key: String, expected: String) {
        #expect(AdminKeyStore.masked(key) == expected)
    }

    @Test func adminKeyPrefixHints() {
        #expect(AdminKeyStore.looksLikeAdminKey(Self.anthropicKey, for: .anthropic))
        #expect(!AdminKeyStore.looksLikeAdminKey("sk-ant-api03-x", for: .anthropic))
        #expect(AdminKeyStore.looksLikeAdminKey(Self.openAIKey, for: .openai))
        #expect(!AdminKeyStore.looksLikeAdminKey("sk-proj-x", for: .openai))
    }

    // MARK: Anthropic

    @Test func anthropicMissingKeyIsNotConfigured() async {
        let http = MockHTTPClient(reply: .init(json: "{}"))
        let provider = AnthropicSpendProvider(keys: store(anthropic: nil), http: http, budget: { nil }, clock: { Self.now })
        await #expect(throws: UsageError.notConfigured) { try await provider.fetch() }
        #expect(http.requests.isEmpty)
    }

    @Test func anthropicRegularAPIKeyNeedsOrganization() async {
        let http = MockHTTPClient(reply: .init(json: "{}"))
        let provider = AnthropicSpendProvider(keys: store(anthropic: "sk-ant-api03-synthetic"), http: http, budget: { nil }, clock: { Self.now })
        await #expect(throws: UsageError.organizationRequired) { try await provider.fetch() }
        #expect(http.requests.isEmpty)
    }

    @Test func anthropicAnalyticsPaginationCentsAndZeroFill() async throws {
        let p1 = try Fixtures.data("anthropic_analytics_p1.json")
        let p2 = try Fixtures.data("anthropic_analytics_p2.json")
        let http = MockHTTPClient { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
            return .init(status: 200, body: page == nil ? p1 : p2)
        }
        let provider = AnthropicSpendProvider(keys: store(), http: http, budget: { 500 }, clock: { Self.now })
        #expect(provider.id == .anthropicAPI)
        let report = try #require(try await provider.fetch().spendReport)

        #expect(http.requests.count == 2)
        for (index, request) in http.requests.enumerated() {
            #expect(request.url?.scheme == "https")
            #expect(request.url?.host == "api.anthropic.com")
            #expect(request.url?.path == "/v1/organizations/analytics/cost")
            var expected = [
                "starting_at": "2026-11-12T00:00:00Z",
                "ending_at": "2026-12-12T00:00:00Z",
                "time_bucket_width": "1d",
                "order_by": "time",
                "order": "asc",
                "group_by[]": "model",
                "limit": "1000",
            ]
            if index == 1 { expected["page"] = "page_MjAyNi0xMi0xMA+/==" }
            #expect(query(request) == expected)
            #expect(request.value(forHTTPHeaderField: "x-api-key") == Self.anthropicKey)
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
            #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "analytics-usage-cost-2026-08-24")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "Clawd/1.0")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(!request.url!.absoluteString.contains("sk-ant"))
        }

        // Dec 9: 412.80 + 0.155; Nov 15: 10.00; Dec 11: 25.00 + 1.00 (null model → "Other")
        #expect(report.today == 26)
        #expect(report.last7Days == .d("438.955"))
        #expect(report.monthToDate == .d("438.955"))
        #expect(report.byModel.map(\.model) == ["claude-opus-5-5", "Other", "claude-haiku-5-5"])
        #expect(report.byModel.map(\.amount) == [.d("437.8"), 1, .d("0.155")])
        #expect(report.daily.count == 30)
        #expect(report.daily.first?.day == TestDates.iso("2026-11-12T00:00:00Z"))
        #expect(report.daily.last?.day == TestDates.iso("2026-12-11T00:00:00Z"))
        #expect(report.daily.first { $0.day == TestDates.iso("2026-11-15T00:00:00Z") }?.amount == 10)
        #expect(report.daily.filter { $0.amount != 0 }.count == 3)
        #expect(report.usesUTCDays)
        #expect(!report.isEstimate)
        #expect(report.budget == 500)
        #expect(report.budgetLeft == .d("61.045"))
        #expect(report.dataAsOf == TestDates.iso("2026-12-11T11:45:00Z"))
        #expect(report.tokensToday == 0)
    }

    @Test(arguments: [400, 403, 404])
    func anthropicFallsBackToLegacyReport(status: Int) async throws {
        let legacy = try Fixtures.data("anthropic_legacy.json")
        let http = MockHTTPClient { request in
            if request.url!.path.hasSuffix("/analytics/cost") {
                return .init(status: status, json: #"{"type":"error","error":{"type":"not_found_error","message":"Not found"}}"#)
            }
            return .init(status: 200, body: legacy)
        }
        let report = try #require(try await AnthropicSpendProvider(keys: store(), http: http, budget: { nil }, clock: { Self.now }).fetch().spendReport)
        #expect(http.requests.count == 2)
        let request = http.requests[1]
        #expect(request.url?.host == "api.anthropic.com")
        #expect(request.url?.path == "/v1/organizations/cost_report")
        #expect(query(request) == [
            "starting_at": "2026-11-12T00:00:00Z",
            "ending_at": "2026-12-12T00:00:00Z",
            "bucket_width": "1d",
            "limit": "31",
            "group_by[]": "description",
        ])
        #expect(request.value(forHTTPHeaderField: "x-api-key") == Self.anthropicKey)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == nil)
        // Dec 10: 1.2345 + 0.7655 (cents → dollars)
        #expect(report.monthToDate == 2)
        #expect(report.today == 0)
        #expect(report.byModel.map(\.model) == ["claude-sonnet-5-5", "Web search"])
        #expect(report.byModel.map(\.amount) == [.d("1.2345"), .d("0.7655")])
        #expect(report.budget == nil)
    }

    static let anthropicErrors: [(Int, String, [String: String], UsageError)] = [
        (401, #"{"error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, [:], .unauthorized),
        (403, #"{"error":{"type":"permission_error","message":"The Admin API is unavailable for individual accounts."}}"#, [:], .organizationRequired),
        (429, "{}", ["Retry-After": "30"], .rateLimited(retryAfter: 30)),
        (500, "{}", [:], .network("Server error (HTTP 500).")),
    ]

    @Test(arguments: anthropicErrors)
    func anthropicErrorMapping(status: Int, body: String, headers: [String: String], expected: UsageError) async {
        let http = MockHTTPClient(reply: .init(status: status, headers: headers, json: body))
        let provider = AnthropicSpendProvider(keys: store(), http: http, budget: { nil }, clock: { Self.now })
        await #expect(throws: expected) { try await provider.fetch() }
        #expect(http.requests.count == 1)
    }

    @Test func anthropicLegacyFailureIsReported() async {
        let http = MockHTTPClient { request in
            request.url!.path.hasSuffix("/analytics/cost") ? .init(status: 404, json: "{}") : .init(status: 404, json: "{}")
        }
        let provider = AnthropicSpendProvider(keys: store(), http: http, budget: { nil }, clock: { Self.now })
        await #expect(throws: UsageError.endpointChanged(status: 404)) { try await provider.fetch() }
    }

    // MARK: OpenAI

    @Test func openAIPaginationDollarsAndExactRequests() async throws {
        let p1 = try Fixtures.data("openai_costs_p1.json")
        let p2 = try Fixtures.data("openai_costs_p2.json")
        let http = MockHTTPClient { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
            return .init(status: 200, body: page == nil ? p1 : p2)
        }
        let provider = OpenAISpendProvider(keys: store(), http: http, budget: { 10 }, clock: { Self.now })
        #expect(provider.id == .openAIAPI)
        let report = try #require(try await provider.fetch().spendReport)

        #expect(http.requests.count == 2)
        for (index, request) in http.requests.enumerated() {
            #expect(request.url?.host == "api.openai.com")
            #expect(request.url?.path == "/v1/organization/costs")
            var expected = [
                "start_time": "1794441600",
                "end_time": "1796990400",
                "bucket_width": "1d",
                "limit": "31",
                "group_by": "line_item",
            ]
            if index == 1 { expected["page"] = "page_AAAA+BBBB=" }
            #expect(query(request) == expected)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.openAIKey)")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "Clawd/1.0")
            #expect(!request.url!.absoluteString.contains("sk-admin"))
        }
        #expect(report.today == .d("3.75"))
        #expect(report.monthToDate == .d("5.01"))
        #expect(report.last7Days == .d("5.01"))
        #expect(report.byModel.map(\.model) == ["gpt-6.2, output", "OpenAI API", "gpt-6.2, input"])
        #expect(report.byModel.map(\.amount) == [.d("4.7"), .d("0.25"), .d("0.06")])
        #expect(report.daily.count == 30)
        #expect(report.daily.last?.amount == .d("3.75"))
        #expect(report.usesUTCDays && !report.isEstimate)
        #expect(report.budgetLeft == .d("4.99"))
    }

    @Test func openAIRetriesWithoutGroupByOn400() async throws {
        let p2 = try Fixtures.data("openai_costs_p2.json")
        let http = MockHTTPClient { request in
            let hasGroup = request.url!.query?.contains("group_by") ?? false
            return hasGroup ? .init(status: 400, json: #"{"error":{"message":"bad group_by"}}"#) : .init(status: 200, body: p2)
        }
        let report = try #require(try await OpenAISpendProvider(keys: store(), http: http, budget: { nil }, clock: { Self.now }).fetch().spendReport)
        #expect(http.requests.count == 2)
        #expect(query(http.requests[1])["group_by"] == nil)
        #expect(report.today == .d("3.75"))
    }

    static let openAIErrors: [(Int, String, UsageError)] = [
        (401, #"{"error":{"message":"Incorrect API key provided"}}"#, .unauthorized),
        (403, #"{"error":{"message":"Missing scopes: api.usage.read"}}"#, .missingScope),
        (403, #"{"error":{"message":"This endpoint requires an admin key for your organization"}}"#, .organizationRequired),
        (404, "{}", .endpointChanged(status: 404)),
        (502, "{}", .network("Server error (HTTP 502).")),
    ]

    @Test(arguments: openAIErrors)
    func openAIErrorMapping(status: Int, body: String, expected: UsageError) async {
        let http = MockHTTPClient(reply: .init(status: status, json: body))
        await #expect(throws: expected) {
            try await OpenAISpendProvider(keys: store(), http: http, budget: { nil }, clock: { Self.now }).fetch()
        }
    }

    @Test func openAIMissingKeyIsNotConfigured() async {
        let http = MockHTTPClient(reply: .init(json: "{}"))
        await #expect(throws: UsageError.notConfigured) {
            try await OpenAISpendProvider(keys: store(openai: nil), http: http, budget: { nil }).fetch()
        }
        #expect(http.requests.isEmpty)
    }

    @Test func queryWindowCoversMonthStartOn31st() {
        let range = AdminSpend.range(now: TestDates.iso("2026-12-31T23:00:00Z"))
        #expect(range.start == TestDates.iso("2026-12-01T00:00:00Z"))
        #expect(range.end == TestDates.iso("2027-01-01T00:00:00Z"))
        #expect(range.end.timeIntervalSince(range.start) <= 31 * 86_400)
        let mid = AdminSpend.range(now: Self.now)
        #expect(mid.start == TestDates.iso("2026-11-12T00:00:00Z"))
    }
}
