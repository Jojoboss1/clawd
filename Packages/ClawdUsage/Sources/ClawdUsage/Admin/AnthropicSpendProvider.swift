import Foundation

/// Anthropic organization spend from the Admin API (UTC days, amounts converted from cents).
/// Primary: `/v1/organizations/analytics/cost`; on 400/403/404 falls back to the legacy
/// `/v1/organizations/cost_report`.
public struct AnthropicSpendProvider: UsageProvider {
    public let id: ProviderID = .anthropicAPI

    static let analyticsEndpoint = "https://api.anthropic.com/v1/organizations/analytics/cost"
    static let legacyEndpoint = "https://api.anthropic.com/v1/organizations/cost_report"
    static let apiVersion = "2026-10-21"
    static let legacyAPIVersion = "2023-06-01"
    static let betaHeader = "analytics-usage-cost-2026-08-24"

    private let keys: AdminKeyStore
    private let http: any HTTPClient
    private let budget: @Sendable () -> Decimal?
    private let clock: @Sendable () -> Date

    public init(
        keys: AdminKeyStore = .init(),
        http: any HTTPClient = URLSessionHTTPClient(),
        budget: @escaping @Sendable () -> Decimal?
    ) {
        self.init(keys: keys, http: http, budget: budget, clock: { Date() })
    }

    init(
        keys: AdminKeyStore,
        http: any HTTPClient,
        budget: @escaping @Sendable () -> Decimal?,
        clock: @escaping @Sendable () -> Date
    ) {
        self.keys = keys
        self.http = http
        self.budget = budget
        self.clock = clock
    }

    public func fetch() async throws -> Snapshot {
        do {
            return .spend(try await fetchReport())
        } catch {
            throw UsageError.wrap(error)
        }
    }

    private func fetchReport() async throws(UsageError) -> SpendReport {
        let key = try AdminSpend.adminKey(keys, .anthropic)
        // A regular API key can never read organization reports.
        if key.hasPrefix("sk-ant-api") { throw .organizationRequired }
        let now = clock()
        let range = AdminSpend.range(now: now)

        if let (entries, refreshedAt) = try await fetchAnalytics(key: key, range: range) {
            return AdminSpend.report(entries: entries, now: now, budget: budget(), dataAsOf: refreshedAt ?? now)
        }
        let entries = try await fetchLegacy(key: key, range: range)
        return AdminSpend.report(entries: entries, now: now, budget: budget(), dataAsOf: now)
    }

    /// nil = endpoint unavailable (400/403/404 on the first page) → use the legacy report.
    private func fetchAnalytics(key: String, range: AdminSpend.Range) async throws(UsageError) -> ([SpendEntry], Date?)? {
        var page: String?
        var items: [JSONValue] = []
        var refreshedAt: Date?
        for pageIndex in 0..<AdminSpend.maxPages {
            let request = Self.analyticsRequest(key: key, range: range, page: page)
            let (data, response) = try await HTTP.send(request, using: http)
            let status = response.statusCode
            guard (200..<300).contains(status) else {
                if pageIndex == 0, [400, 403, 404].contains(status), !AdminSpend.isOrganizationRequired(data) {
                    return nil
                }
                throw AdminSpend.error(for: response, data: data)
            }
            let json = try AdminSpend.decodeObject(data)
            items += json["data"]?.array ?? []
            if refreshedAt == nil { refreshedAt = json["data_refreshed_at", "dataRefreshedAt"]?.date }
            guard json["has_more", "hasMore"]?.bool == true,
                  let next = json["next_page", "nextPage"]?.string, next != page else { break }
            page = next
        }
        return (Self.entries(fromBuckets: items), refreshedAt)
    }

    private func fetchLegacy(key: String, range: AdminSpend.Range) async throws(UsageError) -> [SpendEntry] {
        var page: String?
        var items: [JSONValue] = []
        for _ in 0..<AdminSpend.maxPages {
            let request = Self.legacyRequest(key: key, range: range, page: page)
            let (data, response) = try await HTTP.send(request, using: http)
            guard (200..<300).contains(response.statusCode) else {
                throw AdminSpend.error(for: response, data: data)
            }
            let json = try AdminSpend.decodeObject(data)
            items += json["data"]?.array ?? []
            guard json["has_more", "hasMore"]?.bool == true,
                  let next = json["next_page", "nextPage"]?.string, next != page else { break }
            page = next
        }
        return Self.entries(fromBuckets: items)
    }

    // MARK: Requests

    static func analyticsRequest(key: String, range: AdminSpend.Range, page: String?) -> URLRequest {
        var query: [(String, String)] = [
            ("starting_at", ISODates.rfc3339(range.start)),
            ("ending_at", ISODates.rfc3339(range.end)),
            ("time_bucket_width", "1d"),
            ("order_by", "time"),
            ("order", "asc"),
            ("group_by[]", "model"),
            ("limit", "1000"),
        ]
        if let page { query.append(("page", page)) }
        var request = URLRequest(url: HTTP.url(analyticsEndpoint, query: query))
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    static func legacyRequest(key: String, range: AdminSpend.Range, page: String?) -> URLRequest {
        var query: [(String, String)] = [
            ("starting_at", ISODates.rfc3339(range.start)),
            ("ending_at", ISODates.rfc3339(range.end)),
            ("bucket_width", "1d"),
            ("limit", "31"),
            ("group_by[]", "description"),
        ]
        if let page { query.append(("page", page)) }
        var request = URLRequest(url: HTTP.url(legacyEndpoint, query: query))
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(legacyAPIVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: Parsing

    /// Works for both shapes: analytics rows (`{starting_at, group:{model}, cost:{amount}}`) and
    /// legacy buckets (`{starting_at, results:[{amount, model?, description?}]}`).
    /// Amounts are CENTS (decimal strings) → dollars.
    static func entries(fromBuckets buckets: [JSONValue]) -> [SpendEntry] {
        var entries: [SpendEntry] = []
        for bucket in buckets {
            guard let start = bucket["starting_at", "startingAt", "start_time"]?.date else { continue }
            for row in bucket["results"]?.array ?? [bucket] {
                let cost = row["cost"]
                let cents = cost?["amount"]?.decimal
                    ?? cost?.decimal
                    ?? row["amount"]?.decimal
                    ?? row["amount"]?["value"]?.decimal
                guard let cents else { continue }
                let model = row["group"]?["model"]?.string
                    ?? row["model"]?.string
                    ?? bucket["group"]?["model"]?.string
                    ?? row["description"]?.string
                    ?? "Other"
                entries.append(SpendEntry(date: start, model: model, amount: cents / 100, tokens: 0))
            }
        }
        return entries
    }
}
