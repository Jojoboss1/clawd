import Foundation

/// Premade thoughts for the cloud. Loaded from the bundled Phrases.json; a file at `overrideURL`
/// (same shape) replaces any category it defines.
public final class PhraseBank {
    private var phrases: [String: [String]]
    private var recent: [String: [String]] = [:]
    private var rng: SeededRNG

    public init(overrideURL: URL? = nil, seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        rng = SeededRNG(seed: seed)
        var table = PhraseBank.loadBundled()
        if let overrideURL, let data = try? Data(contentsOf: overrideURL),
           let custom = try? JSONDecoder().decode([String: [String]].self, from: data) {
            for (key, list) in custom where !list.isEmpty { table[key] = list }
        }
        phrases = table
    }

    public static func loadBundled() -> [String: [String]] {
        guard let url = Bundle.module.url(forResource: "Phrases", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: [String]].self, from: data)
        else { return ["musing.general": ["Hmm…"]] }
        return table
    }

    public var categories: [String] { phrases.keys.sorted() }

    public func phrases(for key: String) -> [String] { phrases[key] ?? [] }

    /// Picks a phrase for what Clawd is thinking about, avoiding the last few used in that category.
    public func phrase(for kind: ThoughtKind, date: Date = Date(), usageHigh: Bool = false,
                       calendar: Calendar = .current) -> String {
        var keys: [String] = []
        switch kind {
        case let .activity(source, category):
            if source == .codex {
                if rng.next() % 3 == 0 { keys.append("codex.general") }
                keys.append("codex.\(category.rawValue)")
            }
            keys.append("claude.\(category.rawValue)")
            keys.append("claude.thinking")
        case .musing:
            if usageHigh, rng.next() % 2 == 0 { keys.append("usage.high") }
            let hour = calendar.component(.hour, from: date)
            let timeKey: String? = switch hour {
            case 5..<11: "musing.morning"
            case 18..<22: "musing.evening"
            case 22..<24, 0..<5: "musing.lateNight"
            default: nil
            }
            if let timeKey, rng.next() % 3 == 0 { keys.append(timeKey) }
            keys.append("musing.general")
        }
        for key in keys {
            if let list = phrases[key], !list.isEmpty { return pick(from: list, key: key) }
        }
        return "Hmm…"
    }

    /// A "got your message" thought for the moment you send Claude Code or Codex something.
    public func requestPhrase(for source: ActivitySource) -> String {
        let key = "\(source.rawValue).request"
        if let list = phrases[key], !list.isEmpty { return pick(from: list, key: key) }
        return phrase(for: .activity(source, .thinking))
    }

    private func pick(from list: [String], key: String) -> String {
        let memory = min(8, max(0, list.count - 1))
        var seen = recent[key] ?? []
        let candidates = list.filter { !seen.contains($0) }
        let choice = (candidates.isEmpty ? list : candidates).randomElement(using: &rng)!
        seen.append(choice)
        if seen.count > memory { seen.removeFirst(seen.count - memory) }
        recent[key] = seen
        return choice
    }
}
