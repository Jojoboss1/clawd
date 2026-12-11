import Foundation

/// Shared pieces of the Anthropic / OpenAI Admin API spend providers.
enum AdminSpend {
    static let maxPages = 40

    /// UTC query window: from the earlier of (today − 29 days) and the 1st of this month, to the
    /// start of tomorrow. Always ≤ 31 days, and covers both the 30-day series and month-to-date.
    struct Range: Equatable {
        var start: Date
        var end: Date
        var todayStart: Date
    }

    static func range(now: Date) -> Range {
        let cal = ISODates.utcCalendar
        let today = cal.startOfDay(for: now)
        let thirty = cal.date(byAdding: .day, value: -(SpendAggregator.dailyWindow - 1), to: today) ?? today
        let month = cal.dateInterval(of: .month, for: now)?.start ?? today
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? now
        return Range(start: min(thirty, month), end: tomorrow, todayStart: today)
    }

    /// True if an error body says the key/account can't use the Admin API (e.g. individual accounts).
    static func isOrganizationRequired(_ data: Data) -> Bool {
        guard let message = HTTP.errorMessage(data)?.lowercased() else { return false }
        return message.contains("individual account")
            || message.contains("organization")
            || message.contains("admin api")
            || message.contains("admin key")
    }

    /// Admin-API status mapping.
    static func error(for response: HTTPURLResponse, data: Data) -> UsageError {
        switch response.statusCode {
        case 401: return isOrganizationRequired(data) ? .organizationRequired : .unauthorized
        case 403: return isOrganizationRequired(data) ? .organizationRequired : .missingScope
        case 429: return .rateLimited(retryAfter: HTTP.retryAfter(response))
        case 400..<500: return .endpointChanged(status: response.statusCode)
        default: return .network("Server error (HTTP \(response.statusCode)).")
        }
    }

    static func decodeObject(_ data: Data) throws(UsageError) -> JSONValue {
        guard let json = try? JSONValue.decode(data), json.object != nil else {
            throw .decoding("Response isn't a JSON object.")
        }
        return json
    }

    static func adminKey(_ keys: AdminKeyStore, _ vendor: AdminKeyStore.Vendor) throws(UsageError) -> String {
        do {
            guard let key = try keys.key(for: vendor) else { throw UsageError.notConfigured }
            return key
        } catch {
            throw UsageError.wrap(error)
        }
    }

    static func report(entries: [SpendEntry], now: Date, budget: Decimal?, dataAsOf: Date?) -> SpendReport {
        SpendAggregator.makeReport(
            entries: entries, now: now, calendar: ISODates.utcCalendar,
            isEstimate: false, usesUTCDays: true, budget: budget, dataAsOf: dataAsOf
        )
    }
}
