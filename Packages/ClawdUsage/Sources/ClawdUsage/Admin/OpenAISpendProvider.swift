import Foundation

/// OpenAI organization spend from `GET /v1/organization/costs` (UTC days, amounts in dollars),
/// grouped by `line_item`.
public struct OpenAISpendProvider: UsageProvider {
    public let id: ProviderID = .openAIAPI

    static let endpoint = "https://api.openai.com/v1/organization/costs"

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
        let key = try AdminSpend.adminKey(keys, .openai)
        let now = clock()
        let range = AdminSpend.range(now: now)
        let buckets: [JSONValue]
        if let grouped = try await fetchBuckets(key: key, range: range, now: now, groupByLineItem: true) {
            buckets = grouped
        } else {
            // `group_by` rejected (400): retry ungrouped.
            buckets = try await fetchBuckets(key: key, range: range, now: now, groupByLineItem: false) ?? []
        }
        return AdminSpend.report(entries: Self.entries(fromBuckets: buckets), now: now, budget: budget(), dataAsOf: now)
    }

    /// nil = grouped request rejected with 400 on the first page.
    private func fetchBuckets(key: String, range: AdminSpend.Range, now: Date, groupByLineItem: Bool) async throws(UsageError) -> [JSONValue]? {
        var page: String?
        var buckets: [JSONValue] = []
        for pageIndex in 0..<AdminSpend.maxPages {
            let request = Self.request(key: key, range: range, now: now, groupByLineItem: groupByLineItem, page: page)
            let (data, response) = try await HTTP.send(request, using: http)
            guard (200..<300).contains(response.statusCode) else {
                if pageIndex == 0, groupByLineItem, response.statusCode == 400 { return nil }
                throw AdminSpend.error(for: response, data: data)
            }
            let json = try AdminSpend.decodeObject(data)
            buckets += json["data"]?.array ?? []
            guard json["has_more", "hasMore"]?.bool == true,
                  let next = json["next_page", "nextPage"]?.string, next != page else { break }
            page = next
        }
        return buckets
    }

    static func request(key: String, range: AdminSpend.Range, now: Date, groupByLineItem: Bool = true, page: String?) -> URLRequest {
        var query: [(String, String)] = [
            ("start_time", String(Int(range.start.timeIntervalSince1970))),
            ("end_time", String(Int(now.timeIntervalSince1970))),
            ("bucket_width", "1d"),
            ("limit", "31"),
        ]
        if groupByLineItem { query.append(("group_by", "line_item")) }
        if let page { query.append(("page", page)) }
        var request = URLRequest(url: HTTP.url(endpoint, query: query))
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// `{data:[{start_time, results:[{amount:{value (dollars), currency}, line_item}]}]}`.
    static func entries(fromBuckets buckets: [JSONValue]) -> [SpendEntry] {
        var entries: [SpendEntry] = []
        for bucket in buckets {
            guard let start = bucket["start_time", "startTime"]?.date else { continue }
            for row in bucket["results"]?.array ?? [] {
                guard let dollars = row["amount"]?["value"]?.decimal ?? row["amount"]?.decimal else { continue }
                let lineItem = row["line_item", "lineItem"]?.string
                entries.append(SpendEntry(
                    date: start,
                    model: (lineItem?.isEmpty ?? true) ? "OpenAI API" : lineItem!,
                    amount: dollars,
                    tokens: 0
                ))
            }
        }
        return entries
    }
}
