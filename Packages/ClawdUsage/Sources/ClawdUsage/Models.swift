import Foundation

/// Identifies one usage source shown in the UI.
public enum ProviderID: String, CaseIterable, Sendable, Codable {
    case claudePlan, claudeCode, codexPlan, codexLocal, anthropicAPI, openAIAPI

    public var displayName: String {
        switch self {
        case .claudePlan: "Claude plan"
        case .claudeCode: "Claude Code"
        case .codexPlan: "ChatGPT · Codex"
        case .codexLocal: "Codex (local)"
        case .anthropicAPI: "Anthropic API"
        case .openAIAPI: "OpenAI API"
        }
    }
}

/// One rate-limit window (e.g. the 5-hour or weekly window of a subscription plan).
public struct LimitWindow: Sendable, Codable, Equatable, Identifiable {
    /// Stable key, e.g. "five_hour", "seven_day", "seven_day_opus", "codex_300m".
    public var id: String
    /// Human label, e.g. "5-hour", "Weekly", "Weekly · Opus", "Monthly".
    public var label: String
    /// 0...100 (may exceed 100).
    public var usedPercent: Double
    public var resetsAt: Date?
    public var windowSeconds: Int?

    public var leftPercent: Double { max(0, 100 - usedPercent) }

    public init(id: String, label: String, usedPercent: Double, resetsAt: Date? = nil, windowSeconds: Int? = nil) {
        self.id = id
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.windowSeconds = windowSeconds
    }
}

/// Pay-as-you-go "extra usage" on top of a Claude plan. Amounts are in DOLLARS.
public struct ExtraUsage: Sendable, Codable, Equatable {
    public var isEnabled: Bool
    public var monthlyLimit: Decimal?
    public var usedCredits: Decimal?
    public var utilization: Double?

    public init(isEnabled: Bool, monthlyLimit: Decimal? = nil, usedCredits: Decimal? = nil, utilization: Double? = nil) {
        self.isEnabled = isEnabled
        self.monthlyLimit = monthlyLimit
        self.usedCredits = usedCredits
        self.utilization = utilization
    }
}

/// ChatGPT/Codex credits.
public struct Credits: Sendable, Codable, Equatable {
    public var hasCredits: Bool
    public var unlimited: Bool
    public var balance: String?

    public init(hasCredits: Bool, unlimited: Bool, balance: String? = nil) {
        self.hasCredits = hasCredits
        self.unlimited = unlimited
        self.balance = balance
    }
}

public enum DataSource: Sendable, Codable, Equatable {
    case live
    /// Values recovered from local logs; `asOf` is when they were recorded.
    case logSnapshot(asOf: Date)
    /// Values Claude Code passed to Clawd's status line script; `asOf` is when it last did.
    case claudeCode(asOf: Date)
}

/// "max" → "Max", "team_premium" → "Team Premium".
enum PlanNames {
    static func display(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        return raw
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

public struct PlanLimits: Sendable, Codable, Equatable {
    public var planName: String?
    public var windows: [LimitWindow]
    public var extra: ExtraUsage?
    public var credits: Credits?
    public var source: DataSource
    public var note: String?

    public init(
        planName: String? = nil,
        windows: [LimitWindow] = [],
        extra: ExtraUsage? = nil,
        credits: Credits? = nil,
        source: DataSource = .live,
        note: String? = nil
    ) {
        self.planName = planName
        self.windows = windows
        self.extra = extra
        self.credits = credits
        self.source = source
        self.note = note
    }
}

public struct DailyAmount: Sendable, Codable, Equatable, Identifiable {
    /// Start of the day (local or UTC, see `SpendReport.usesUTCDays`).
    public var day: Date
    public var amount: Decimal
    public var tokens: Int
    public var id: Date { day }

    public init(day: Date, amount: Decimal, tokens: Int) {
        self.day = day
        self.amount = amount
        self.tokens = tokens
    }
}

public struct ModelAmount: Sendable, Codable, Equatable, Identifiable {
    public var model: String
    public var amount: Decimal
    public var tokens: Int
    public var id: String { model }

    public init(model: String, amount: Decimal, tokens: Int) {
        self.model = model
        self.amount = amount
        self.tokens = tokens
    }
}

public struct SpendReport: Sendable, Codable, Equatable {
    /// "USD"
    public var currency: String
    public var today: Decimal
    public var last7Days: Decimal
    public var monthToDate: Decimal
    public var tokensToday: Int
    public var tokensMonth: Int
    /// Last 30 days, oldest first, zero-filled.
    public var daily: [DailyAmount]
    /// Month-to-date, descending amount.
    public var byModel: [ModelAmount]
    /// Monthly budget (API cards); left = budget - monthToDate.
    public var budget: Decimal?
    public var dataAsOf: Date?
    /// True for local-log estimates.
    public var isEstimate: Bool
    public var unpricedModels: [String]
    public var usesUTCDays: Bool

    public init(
        currency: String = "USD",
        today: Decimal = 0,
        last7Days: Decimal = 0,
        monthToDate: Decimal = 0,
        tokensToday: Int = 0,
        tokensMonth: Int = 0,
        daily: [DailyAmount] = [],
        byModel: [ModelAmount] = [],
        budget: Decimal? = nil,
        dataAsOf: Date? = nil,
        isEstimate: Bool = false,
        unpricedModels: [String] = [],
        usesUTCDays: Bool = false
    ) {
        self.currency = currency
        self.today = today
        self.last7Days = last7Days
        self.monthToDate = monthToDate
        self.tokensToday = tokensToday
        self.tokensMonth = tokensMonth
        self.daily = daily
        self.byModel = byModel
        self.budget = budget
        self.dataAsOf = dataAsOf
        self.isEstimate = isEstimate
        self.unpricedModels = unpricedModels
        self.usesUTCDays = usesUTCDays
    }

    /// `budget - monthToDate`, when a budget is set.
    public var budgetLeft: Decimal? { budget.map { $0 - monthToDate } }
}

public enum Snapshot: Sendable, Codable, Equatable {
    case plan(PlanLimits)
    case spend(SpendReport)

    public var planLimits: PlanLimits? {
        if case .plan(let p) = self { return p }
        return nil
    }

    public var spendReport: SpendReport? {
        if case .spend(let s) = self { return s }
        return nil
    }
}
