import Foundation

/// ChatGPT/Codex plan limits. Live from `GET {chatgpt_base_url}/wham/usage` using Codex's login
/// (`~/.codex/auth.json`); falls back to the newest `rate_limits` recorded in Codex's rollout logs
/// when the live call isn't possible (expired token, offline, endpoint change).
/// Tokens are never refreshed by Clawd.
public struct CodexPlanProvider: UsageProvider {
    public let id: ProviderID = .codexPlan
    public let codexHome: URL
    private let http: any HTTPClient
    private let clock: @Sendable () -> Date

    public init(codexHome: URL = CodexPlanProvider.defaultCodexHome, http: any HTTPClient = URLSessionHTTPClient()) {
        self.init(codexHome: codexHome, http: http, clock: { Date() })
    }

    init(codexHome: URL, http: any HTTPClient, clock: @escaping @Sendable () -> Date) {
        self.codexHome = codexHome
        self.http = http
        self.clock = clock
    }

    /// `$CODEX_HOME` or `~/.codex`.
    public static var defaultCodexHome: URL { CodexPaths.defaultHome }

    public func fetch() async throws -> Snapshot {
        let now = clock()
        guard CodexPaths.isDirectory(codexHome) else { throw UsageError.notConfigured }

        var liveError: UsageError = .notConfigured
        do {
            return .plan(try await fetchLive(now: now))
        } catch {
            liveError = error
        }

        let sample = CodexRollout.latestRateLimits(sessionsDir: CodexPaths.sessions(codexHome))
        if let sample {
            var limits = CodexRollout.planLimits(
                from: sample.rateLimits, reference: sample.asOf, now: now, source: .logSnapshot(asOf: sample.asOf))
            if limits.planName == nil, let auth = try? CodexAuth.load(codexHome: codexHome), let token = auth.accessToken {
                limits.planName = PlanNames.display(
                    JWT.payload(token)?["https://api.openai.com/auth"]?["chatgpt_plan_type"]?.string)
            }
            return .plan(limits)
        }
        throw liveError
    }

    private func fetchLive(now: Date) async throws(UsageError) -> PlanLimits {
        let auth = try CodexAuth.load(codexHome: codexHome)
        guard let token = auth.accessToken else { throw .notConfigured }
        if let exp = auth.accessTokenExpiry, exp <= now {
            throw .tokenExpired(hint: "Open Codex to refresh your login")
        }
        guard let url = CodexConfig.usageURL(baseURL: CodexConfig.chatGPTBaseURL(codexHome: codexHome)) else {
            throw .notConfigured
        }
        let request = Self.makeRequest(url: url, token: token, accountID: auth.accountId)
        let (data, response) = try await HTTP.send(request, using: http)
        try HTTP.check(response)
        guard let json = try? JSONValue.decode(data), json.object != nil else {
            throw .decoding("Usage response isn't a JSON object.")
        }
        let limits = CodexRollout.planLimits(from: json, reference: now, now: now, source: .live)
        guard !limits.windows.isEmpty || limits.credits != nil || limits.planName != nil else { throw .noData }
        return limits
    }

    static func makeRequest(url: URL, token: String, accountID: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }
}
