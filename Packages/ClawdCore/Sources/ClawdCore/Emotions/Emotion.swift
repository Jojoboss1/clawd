import Foundation

/// The 20 things Clawd can feel.
public enum Emotion: String, CaseIterable, Sendable, Codable {
    case wave
    case happyBounce
    case giggle
    case loveStruck
    case surprised
    case confused
    case yawn
    case dizzy
    case coolShades
    case celebrate
    case worried
    case deflated
    case grumpy
    case wink
    case dance
    case shy
    case sneeze
    case flex
    case snack
    case twirl

    public var displayName: String {
        switch self {
        case .wave: "Wave"
        case .happyBounce: "Happy hop"
        case .giggle: "Giggle"
        case .loveStruck: "Love-struck"
        case .surprised: "Surprised"
        case .confused: "Confused"
        case .yawn: "Yawn"
        case .dizzy: "Dizzy"
        case .coolShades: "Cool shades"
        case .celebrate: "Celebrate"
        case .worried: "Worried"
        case .deflated: "Deflated"
        case .grumpy: "Grumpy"
        case .wink: "Wink"
        case .dance: "Dance"
        case .shy: "Shy"
        case .sneeze: "Sneeze"
        case .flex: "Flex"
        case .snack: "Snack time"
        case .twirl: "Twirl"
        }
    }

    public var emoji: String {
        switch self {
        case .wave: "👋"
        case .happyBounce: "😄"
        case .giggle: "🤭"
        case .loveStruck: "😍"
        case .surprised: "😮"
        case .confused: "🤔"
        case .yawn: "🥱"
        case .dizzy: "😵‍💫"
        case .coolShades: "😎"
        case .celebrate: "🎉"
        case .worried: "😰"
        case .deflated: "🫠"
        case .grumpy: "😤"
        case .wink: "😉"
        case .dance: "🕺"
        case .shy: "☺️"
        case .sneeze: "🤧"
        case .flex: "💪"
        case .snack: "🍪"
        case .twirl: "🌀"
        }
    }

    /// Emotions Clawd plays on his own when idle (shuffled, no repeats until all were used).
    public static let randomPool: [Emotion] = [
        .dance, .coolShades, .sneeze, .snack, .twirl, .giggle, .wink, .confused, .flex, .loveStruck, .happyBounce,
    ]

    /// Quick reactions to a single click.
    public static let clickReactions: [Emotion] = [.happyBounce, .giggle, .wink, .wave]

    public var duration: Double { EmotionCatalog.clip(for: self).duration }
}
