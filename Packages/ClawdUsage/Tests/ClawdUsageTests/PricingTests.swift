import Foundation
import Testing
@testable import ClawdUsage

@Suite("Pricing & CostCalculator")
struct PricingTests {
    let table = PricingTable.bundled

    @Test func bundledTableLoadsAllEntries() throws {
        #expect(table.entries.count == 21)
        let haiku = try #require(table.entry(for: "claude-haiku-5-5"))
        #expect(haiku.input == .d("0.10"))
        #expect(haiku.output == .d("0.50"))
        #expect(haiku.longContext == PricingTable.LongContextTier(thresholdTokens: 100_000, input: .d("0.50"), output: .d("2.50")))
        let fable = try #require(table.entry(for: "claude-fable-5-2"))
        #expect(fable.cacheReadMultiplier == .d("0.025"))
        #expect(fable.fastInput == 16 && fable.fastOutput == 80)
    }

    @Test(arguments: [
        ("claude-haiku-4-5-20251001", "claude-haiku-4-5"),
        ("claude-opus-4-20250514", "claude-opus-4"),
        ("claude-opus-4-1-20250805", "claude-opus-4-1"),
        ("claude-opus-5-5", "claude-opus-5-5"),
        ("claude-opus-5", "claude-opus-5"),
        ("claude-opus-5-20261101", "claude-opus-5"),
        ("claude-fable-5-2", "claude-fable-5-2"),
        ("claude-fable-5-1", "claude-fable-5-1"),
        ("claude-mythos-5", "claude-mythos-5"),
        ("claude-sonnet-4-6", "claude-sonnet-4-6"),
        ("claude-sonnet-4-20250514", "claude-sonnet-4"),
        ("us.anthropic.claude-sonnet-4-5-20250929-v1:0", "claude-sonnet-4-5"),
        ("claude-opus-5-5[1m]", "claude-opus-5-5"),
        ("Claude-Opus-4-8", "claude-opus-4-8"),
    ])
    func longestPrefixMatch(model: String, expectedPrefix: String) {
        #expect(table.entry(for: model)?.prefix == expectedPrefix)
    }

    @Test(arguments: ["claude-opus-4-9", "claude-opus-5-6", "claude-sonnet-6", "gpt-6.2-astra", "<synthetic>", "", "claude-3-5-sonnet-20241022", "claude-opus-55"])
    func unknownModelsAreNeverGuessed(model: String) {
        #expect(table.entry(for: model) == nil)
        #expect(CostCalculator.cost(model: model, usage: TokenUsage(inputTokens: 1000), pricing: table) == nil)
    }

    @Test func cacheWrites5mVs1h() {
        // sonnet-4-6: $3 in / $15 out / cache read 0.1x
        let usage = TokenUsage(inputTokens: 1000, outputTokens: 500, cacheWrite5mTokens: 2000, cacheWrite1hTokens: 3000, cacheReadTokens: 10_000)
        // 1000*3 + 2000*3*1.25 + 3000*3*2 + 10000*3*0.1 + 500*15 = 3000+7500+18000+3000+7500 = 39000 → $0.039
        #expect(CostCalculator.cost(model: "claude-sonnet-4-6", usage: usage, pricing: table) == .d("0.039"))
    }

    @Test func fastModeUsesFastRatesWithCacheMultipliersOnTop() {
        // opus-5-5 fast: $8 in / $40 out, cache read 0.05x
        let usage = TokenUsage(inputTokens: 1000, outputTokens: 1000, cacheWrite5mTokens: 1000, cacheReadTokens: 10_000, isFast: true)
        // 1000*8 + 1000*40 + 1000*8*1.25 + 10000*8*0.05 = 8000+40000+10000+4000 = 62000
        #expect(CostCalculator.cost(model: "claude-opus-5-5", usage: usage, pricing: table) == .d("0.062"))
        // Models without fast prices fall back to standard rates.
        let sonnet = TokenUsage(inputTokens: 1_000_000, isFast: true)
        #expect(CostCalculator.cost(model: "claude-sonnet-4-6", usage: sonnet, pricing: table) == 3)
    }

    @Test func usInferenceMultipliesTokensButNotWebSearch() {
        let usage = TokenUsage(inputTokens: 1_000_000, webSearchRequests: 3, isUSInference: true)
        // $3 * 1.1 + 3 * $0.01
        #expect(CostCalculator.cost(model: "claude-sonnet-4-6", usage: usage, pricing: table) == .d("3.33"))
    }

    @Test func haiku55LongContextTierSwitchesAbove100k() {
        let atThreshold = TokenUsage(inputTokens: 50_000, outputTokens: 1000, cacheReadTokens: 50_000)
        // 50000*0.10 + 50000*0.10*0.1 + 1000*0.50 = 5000 + 500 + 500 = 6000
        #expect(CostCalculator.cost(model: "claude-haiku-5-5", usage: atThreshold, pricing: table) == .d("0.006"))
        let above = TokenUsage(inputTokens: 50_001, outputTokens: 1000, cacheReadTokens: 50_000)
        // 50001*0.50 + 50000*0.50*0.1 + 1000*2.50 = 25000.5 + 2500 + 2500 = 30000.5
        #expect(CostCalculator.cost(model: "claude-haiku-5-5", usage: above, pricing: table) == .d("0.0300005"))
    }

    @Test func datedSuffixIsPricedLikeItsBase() {
        let usage = TokenUsage(inputTokens: 100, outputTokens: 50)
        // haiku-4-5: 100*1 + 50*5 = 350
        #expect(CostCalculator.cost(model: "claude-haiku-4-5-20251001", usage: usage, pricing: table) == .d("0.00035"))
    }

    @Test func opus4LegacyAndCurrentPrices() {
        let usage = TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000)
        #expect(CostCalculator.cost(model: "claude-opus-4-1", usage: usage, pricing: table) == 90)
        #expect(CostCalculator.cost(model: "claude-opus-4-8", usage: usage, pricing: table) == 30)
        #expect(CostCalculator.cost(model: "claude-opus-5", usage: usage, pricing: table) == 30)
        #expect(CostCalculator.cost(model: "claude-opus-5-5", usage: usage, pricing: table) == 24)
        #expect(CostCalculator.cost(model: "claude-fable-5-2", usage: TokenUsage(cacheReadTokens: 1_000_000), pricing: table) == .d("0.2"))
    }

    @Test func overrideFileReplacesAndExtendsEntries() throws {
        let temp = TempDir()
        let url = try temp.write("Pricing.json", """
        {"models":[
          {"prefix":"claude-opus-5-5","input":"1","output":2,"cacheReadMultiplier":0.5},
          {"prefix":"gpt-6.2","input":2,"output":8,"cacheReadMultiplier":0.1}
        ]}
        """)
        let custom = PricingTable.load(overrideURL: url)
        #expect(custom.entries.count == 22)
        #expect(custom.entry(for: "claude-opus-5-5")?.input == 1)
        #expect(custom.entry(for: "claude-opus-5")?.input == 5)
        #expect(custom.entry(for: "gpt-6.2-astra")?.prefix == "gpt-6.2")
        // input 1000 (200 cached) → 800*2 + 200*2*0.1 + 100*8 = 2440
        let cost = CostCalculator.openAICost(model: "gpt-6.2-astra", inputTokens: 1000, cachedInputTokens: 200, outputTokens: 100, pricing: custom)
        #expect(cost == .d("0.00244"))
        #expect(CostCalculator.openAICost(model: "gpt-6.2-astra", inputTokens: 1, cachedInputTokens: 0, outputTokens: 1, pricing: table) == nil)
    }

    @Test func missingOrBrokenOverrideFallsBackToBundled() throws {
        let temp = TempDir()
        #expect(PricingTable.load(overrideURL: temp.file("nope.json")) == .bundled)
        let broken = try temp.write("broken.json", "{ not json")
        #expect(PricingTable.load(overrideURL: broken) == .bundled)
        #expect(PricingTable.load(overrideURL: nil) == .bundled)
    }

    @Test func tokenTotals() {
        let usage = TokenUsage(inputTokens: 1, outputTokens: 2, cacheWrite5mTokens: 3, cacheWrite1hTokens: 4, cacheReadTokens: 5)
        #expect(usage.promptTokens == 13)
        #expect(usage.totalTokens == 15)
    }
}
