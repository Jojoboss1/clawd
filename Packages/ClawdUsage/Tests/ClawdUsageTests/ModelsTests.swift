import Foundation
import Testing
@testable import ClawdUsage

@Suite("Models & errors")
struct ModelsTests {
    @Test func displayNames() {
        #expect(ProviderID.allCases.map(\.displayName) == [
            "Claude plan", "Claude Code", "ChatGPT · Codex", "Codex (local)", "Anthropic API", "OpenAI API",
        ])
    }

    @Test func leftPercent() {
        #expect(LimitWindow(id: "a", label: "A", usedPercent: 30).leftPercent == 70)
        #expect(LimitWindow(id: "a", label: "A", usedPercent: 120).leftPercent == 0)
    }

    @Test func setupIssues() {
        let setup: [UsageError] = [.notConfigured, .keychainApprovalNeeded, .keychainDenied, .organizationRequired]
        let transient: [UsageError] = [.tokenExpired(hint: "x"), .unauthorized, .missingScope, .rateLimited(retryAfter: nil),
                                       .endpointChanged(status: 404), .network("x"), .decoding("x"), .noData]
        #expect(setup.allSatisfy { $0.isSetupIssue })
        #expect(!transient.contains { $0.isSetupIssue })
        #expect((setup + transient).allSatisfy { !$0.message.isEmpty })
    }

    @Test func messages() {
        #expect(UsageError.tokenExpired(hint: "Open Claude Code to refresh your login").message == "Open Claude Code to refresh your login")
        #expect(UsageError.rateLimited(retryAfter: 120).message == "Rate limited. Retrying in 2 min.")
        #expect(UsageError.rateLimited(retryAfter: 30).message == "Rate limited. Retrying in a minute.")
        #expect(UsageError.endpointChanged(status: 404).message.contains("404"))
    }

    @Test func wrapMapsForeignErrors() {
        #expect(UsageError.wrap(URLError(.timedOut)) == .network("The request timed out."))
        #expect(UsageError.wrap(KeychainError.interactionRequired) == .keychainApprovalNeeded)
        #expect(UsageError.wrap(CancellationError()) == .network("Cancelled."))
        #expect(UsageError.wrap(UsageError.noData) == .noData)
    }

    @Test func snapshotsRoundTripThroughCodable() throws {
        let plan = Snapshot.plan(PlanLimits(
            planName: "Max",
            windows: [LimitWindow(id: "five_hour", label: "5-hour", usedPercent: 12.5, resetsAt: Date(timeIntervalSince1970: 1_797_001_200), windowSeconds: 18_000)],
            extra: ExtraUsage(isEnabled: true, monthlyLimit: 50, usedCredits: .d("12.34"), utilization: 24.68),
            credits: Credits(hasCredits: true, unlimited: false, balance: "1"),
            source: .logSnapshot(asOf: Date(timeIntervalSince1970: 1_796_990_400)),
            note: "n"
        ))
        let spend = Snapshot.spend(SpendReport(
            today: .d("1.23"), last7Days: 5, monthToDate: .d("9.99"), tokensToday: 10, tokensMonth: 20,
            daily: [DailyAmount(day: Date(timeIntervalSince1970: 1_796_947_200), amount: .d("1.23"), tokens: 10)],
            byModel: [ModelAmount(model: "m", amount: .d("9.99"), tokens: 20)],
            budget: 100, dataAsOf: Date(timeIntervalSince1970: 1_796_990_400), isEstimate: true, unpricedModels: ["x"], usesUTCDays: true
        ))
        for snapshot in [plan, spend] {
            let decoded = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(snapshot))
            #expect(decoded == snapshot)
        }
        #expect(plan.planLimits?.planName == "Max" && plan.spendReport == nil)
        #expect(spend.spendReport?.budgetLeft == .d("90.01"))

        let errors: [UsageError] = [.tokenExpired(hint: "h"), .rateLimited(retryAfter: 3), .endpointChanged(status: 410), .network("n")]
        for error in errors {
            #expect(try JSONDecoder().decode(UsageError.self, from: JSONEncoder().encode(error)) == error)
        }
    }

    @Test func identifiables() {
        let day = Date(timeIntervalSince1970: 0)
        #expect(DailyAmount(day: day, amount: 0, tokens: 0).id == day)
        #expect(ModelAmount(model: "m", amount: 0, tokens: 0).id == "m")
    }
}
