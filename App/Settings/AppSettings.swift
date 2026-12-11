import Foundation
import Observation
import ClawdCore

enum ClawdSize: String, CaseIterable, Identifiable {
    case small, medium, large, extraLarge
    var id: String { rawValue }

    /// Points per design unit (Clawd is 66 × 52 units).
    var scale: CGFloat {
        switch self {
        case .small: 1.0
        case .medium: 1.4
        case .large: 1.9
        case .extraLarge: 2.5
        }
    }

    var displayName: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        case .extraLarge: "Extra large"
        }
    }
}

enum PaletteChoice: String, CaseIterable, Identifiable {
    case classic, print
    var id: String { rawValue }
    var displayName: String { self == .classic ? "Classic" : "3D print" }
}

/// All user preferences, stored in UserDefaults. API keys live in the Keychain, never here.
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    var showClawd: Bool { didSet { save(showClawd, "showClawd") } }
    var size: ClawdSize { didSet { save(size.rawValue, "size") } }
    var palette: PaletteChoice { didSet { save(palette.rawValue, "palette") } }
    var emotionFrequency: EmotionFrequency { didSet { save(emotionFrequency.rawValue, "emotionFrequency") } }
    var musingsEnabled: Bool { didSet { save(musingsEnabled, "musingsEnabled") } }
    /// 0 = never.
    var sleepAfterMinutes: Int { didSet { save(sleepAfterMinutes, "sleepAfterMinutes") } }
    var usageReactions: Bool { didSet { save(usageReactions, "usageReactions") } }
    /// 0.5 ... 0.95
    var warnThreshold: Double { didSet { save(warnThreshold, "warnThreshold") } }
    var menuBarPercent: Bool { didSet { save(menuBarPercent, "menuBarPercent") } }

    // Usage sources
    var claudePlanEnabled: Bool { didSet { save(claudePlanEnabled, "src.claudePlan") } }
    var claudeLocalEnabled: Bool { didSet { save(claudeLocalEnabled, "src.claudeLocal") } }
    var codexPlanEnabled: Bool { didSet { save(codexPlanEnabled, "src.codexPlan") } }
    var codexLocalEnabled: Bool { didSet { save(codexLocalEnabled, "src.codexLocal") } }
    var anthropicAPIEnabled: Bool { didSet { save(anthropicAPIEnabled, "src.anthropicAPI") } }
    var openAIAPIEnabled: Bool { didSet { save(openAIAPIEnabled, "src.openAIAPI") } }
    /// Monthly budgets in USD; 0 = not set.
    var anthropicBudget: Double { didSet { save(anthropicBudget, "budget.anthropic") } }
    var openAIBudget: Double { didSet { save(openAIBudget, "budget.openai") } }
    /// Opt-in: ask ChatGPT for live Codex limits with the Codex login. Off = read limits from Codex's own logs.
    var codexLiveEnabled: Bool { didSet { save(codexLiveEnabled, "codexLiveEnabled") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) as? Bool ?? d }
        func double(_ k: String, _ d: Double) -> Double { defaults.object(forKey: k) as? Double ?? d }
        showClawd = bool("showClawd", true)
        size = ClawdSize(rawValue: defaults.string(forKey: "size") ?? "") ?? .medium
        palette = PaletteChoice(rawValue: defaults.string(forKey: "palette") ?? "") ?? .classic
        emotionFrequency = EmotionFrequency(rawValue: defaults.string(forKey: "emotionFrequency") ?? "") ?? .normal
        musingsEnabled = bool("musingsEnabled", true)
        sleepAfterMinutes = defaults.object(forKey: "sleepAfterMinutes") as? Int ?? 10
        usageReactions = bool("usageReactions", true)
        warnThreshold = double("warnThreshold", 0.8)
        menuBarPercent = bool("menuBarPercent", false)
        claudePlanEnabled = bool("src.claudePlan", true)
        claudeLocalEnabled = bool("src.claudeLocal", true)
        codexPlanEnabled = bool("src.codexPlan", true)
        codexLocalEnabled = bool("src.codexLocal", true)
        anthropicAPIEnabled = bool("src.anthropicAPI", true)
        openAIAPIEnabled = bool("src.openAIAPI", true)
        anthropicBudget = double("budget.anthropic", 0)
        openAIBudget = double("budget.openai", 0)
        codexLiveEnabled = bool("codexLiveEnabled", false)
    }

    var behaviorSettings: BehaviorSettings {
        BehaviorSettings(emotionFrequency: emotionFrequency,
                         musingsEnabled: musingsEnabled,
                         sleepAfter: sleepAfterMinutes > 0 ? Double(sleepAfterMinutes) * 60 : nil)
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }
}
