import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

struct RGB: Equatable {
    var r, g, b: Double
    init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }
    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    func mix(_ o: RGB, _ t: Double) -> RGB {
        RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t)
    }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

struct ClawdPalette: Equatable {
    var top: RGB
    var bottom: RGB
    var rim: RGB

    static let classic = ClawdPalette(top: RGB(0xF2A37F), bottom: RGB(0xD97757), rim: RGB(0xB4583A))
    static let print = ClawdPalette(top: RGB(0xFFA45C), bottom: RGB(0xEF7A2C), rim: RGB(0xC45A16))

    static func from(_ choice: PaletteChoice) -> ClawdPalette { choice == .classic ? .classic : .print }

    /// Towards an angry red (grumpy).
    func tinted(_ t: Double) -> ClawdPalette {
        guard t > 0.001 else { return self }
        let k = min(1, t) * 0.75
        return ClawdPalette(top: top.mix(RGB(0xF06A5A), k), bottom: bottom.mix(RGB(0xC8372D), k), rim: rim.mix(RGB(0x8E211B), k))
    }

    // Fixed colours (sRGB hex), drawn through Core Graphics.
    static let eye: UInt32 = 0x2A1812
    static let mouth: UInt32 = 0x3A1A10
    static let tongue: UInt32 = 0xF0807A
    static let blush: UInt32 = 0xFF6F86
    static let heart: UInt32 = 0xFF5C8A
    static let gold: UInt32 = 0xFFC63D
    static let water: UInt32 = 0x69C3FF
    static let ink: UInt32 = 0x4A2618
    static let sleepyBlue: UInt32 = 0x7A8BB0
    static let confetti: [UInt32] = [0xFF5C8A, 0xFFC63D, 0x5BC8FF, 0x6FDB8A, 0xB07BFF, 0xFF9E52]
}
