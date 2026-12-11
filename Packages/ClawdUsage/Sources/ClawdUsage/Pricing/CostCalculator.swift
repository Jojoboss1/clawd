import Foundation

/// Token usage of one Anthropic API response (Claude Code log line).
public struct TokenUsage: Sendable, Codable, Equatable, Hashable {
    public var inputTokens: Int
    public var outputTokens: Int
    /// 5-minute cache writes (also used when the log has no 5m/1h breakdown).
    public var cacheWrite5mTokens: Int
    public var cacheWrite1hTokens: Int
    public var cacheReadTokens: Int
    public var webSearchRequests: Int
    /// `usage.speed == "fast"`.
    public var isFast: Bool
    /// `usage.inference_geo == "us"` (1.1× token prices).
    public var isUSInference: Bool

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheWrite5mTokens: Int = 0,
        cacheWrite1hTokens: Int = 0,
        cacheReadTokens: Int = 0,
        webSearchRequests: Int = 0,
        isFast: Bool = false,
        isUSInference: Bool = false
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheWrite5mTokens = cacheWrite5mTokens
        self.cacheWrite1hTokens = cacheWrite1hTokens
        self.cacheReadTokens = cacheReadTokens
        self.webSearchRequests = webSearchRequests
        self.isFast = isFast
        self.isUSInference = isUSInference
    }

    /// Input + all cache tokens (what the long-context tier threshold is compared against).
    public var promptTokens: Int { inputTokens + cacheWrite5mTokens + cacheWrite1hTokens + cacheReadTokens }
    /// Every token processed: prompt (incl. cache reads/writes) + output.
    public var totalTokens: Int { promptTokens + outputTokens }
}

public enum CostCalculator {
    static let million = Decimal(1_000_000)
    static let cacheWrite5mMultiplier = Decimal(125) / 100
    static let cacheWrite1hMultiplier = Decimal(2)
    static let usInferenceMultiplier = Decimal(11) / 10
    /// USD per web search request.
    public static let webSearchPrice = Decimal(1) / 100

    /// USD cost of one response, or nil when the model has no price (never guessed).
    public static func cost(model: String, usage: TokenUsage, pricing: PricingTable) -> Decimal? {
        guard let entry = pricing.entry(for: model) else { return nil }
        return cost(usage: usage, entry: entry)
    }

    public static func cost(usage: TokenUsage, entry: PricingTable.Entry) -> Decimal {
        var inRate = entry.input
        var outRate = entry.output
        if let tier = entry.longContext, usage.promptTokens > tier.thresholdTokens {
            inRate = tier.input
            outRate = tier.output
        }
        if usage.isFast {
            inRate = entry.fastInput ?? inRate
            outRate = entry.fastOutput ?? outRate
        }
        var tokens = Decimal(usage.inputTokens) * inRate
        tokens += Decimal(usage.cacheWrite5mTokens) * inRate * cacheWrite5mMultiplier
        tokens += Decimal(usage.cacheWrite1hTokens) * inRate * cacheWrite1hMultiplier
        tokens += Decimal(usage.cacheReadTokens) * inRate * entry.cacheReadMultiplier
        tokens += Decimal(usage.outputTokens) * outRate
        tokens /= million
        if usage.isUSInference { tokens *= usInferenceMultiplier }
        return tokens + Decimal(usage.webSearchRequests) * webSearchPrice
    }

    /// OpenAI-style usage, where `inputTokens` already includes `cachedInputTokens`.
    public static func openAICost(
        model: String,
        inputTokens: Int,
        cachedInputTokens: Int,
        outputTokens: Int,
        pricing: PricingTable
    ) -> Decimal? {
        guard let entry = pricing.entry(for: model) else { return nil }
        let cached = min(max(0, cachedInputTokens), max(0, inputTokens))
        let usage = TokenUsage(inputTokens: max(0, inputTokens - cached), outputTokens: max(0, outputTokens), cacheReadTokens: cached)
        return cost(usage: usage, entry: entry)
    }
}
