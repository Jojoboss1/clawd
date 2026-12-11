import Foundation

/// One dated cost/token item fed into a `SpendReport`.
struct SpendEntry: Sendable, Equatable {
    var date: Date
    var model: String
    /// nil = model has no price (tokens still count).
    var amount: Decimal?
    var tokens: Int
}

enum SpendAggregator {
    static let dailyWindow = 30

    /// Builds a report by `calendar` days: today, last 7 days (incl. today), month-to-date,
    /// a zero-filled 30-day series (oldest first) and month-to-date per model (descending).
    static func makeReport(
        entries: [SpendEntry],
        now: Date,
        calendar: Calendar,
        isEstimate: Bool,
        usesUTCDays: Bool,
        budget: Decimal?,
        dataAsOf: Date?,
        currency: String = "USD"
    ) -> SpendReport {
        let todayStart = calendar.startOfDay(for: now)
        let days: [Date] = (0..<dailyWindow).reversed().map {
            calendar.date(byAdding: .day, value: -$0, to: todayStart) ?? todayStart
        }
        let windowStart = days.first ?? todayStart
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? now
        let sevenStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? todayStart
        let earliest = min(windowStart, monthStart)

        var perDay: [Date: (amount: Decimal, tokens: Int)] = [:]
        var perModel: [String: (amount: Decimal, tokens: Int)] = [:]
        var unpriced = Set<String>()
        var today = Decimal(0), last7 = Decimal(0), month = Decimal(0)
        var tokensToday = 0, tokensMonth = 0

        for e in entries where e.date >= earliest && e.date < tomorrowStart {
            let amount = e.amount ?? 0
            if e.amount == nil, e.tokens > 0 { unpriced.insert(e.model) }
            let day = calendar.startOfDay(for: e.date)
            if day >= windowStart {
                var d = perDay[day] ?? (0, 0)
                d.amount += amount
                d.tokens += e.tokens
                perDay[day] = d
            }
            if day == todayStart {
                today += amount
                tokensToday += e.tokens
            }
            if day >= sevenStart { last7 += amount }
            if e.date >= monthStart {
                month += amount
                tokensMonth += e.tokens
                var m = perModel[e.model] ?? (0, 0)
                m.amount += amount
                m.tokens += e.tokens
                perModel[e.model] = m
            }
        }

        let daily = days.map { day in
            let d = perDay[day] ?? (0, 0)
            return DailyAmount(day: day, amount: d.amount, tokens: d.tokens)
        }
        let byModel = perModel
            .map { ModelAmount(model: $0.key, amount: $0.value.amount, tokens: $0.value.tokens) }
            .sorted {
                if $0.amount != $1.amount { return $0.amount > $1.amount }
                if $0.tokens != $1.tokens { return $0.tokens > $1.tokens }
                return $0.model < $1.model
            }
        return SpendReport(
            currency: currency,
            today: today,
            last7Days: last7,
            monthToDate: month,
            tokensToday: tokensToday,
            tokensMonth: tokensMonth,
            daily: daily,
            byModel: byModel,
            budget: budget,
            dataAsOf: dataAsOf,
            isEstimate: isEstimate,
            unpricedModels: unpriced.sorted(),
            usesUTCDays: usesUTCDays
        )
    }
}
