import Foundation

/// Easing curves used by keyframe segments. `apply` maps progress 0...1 to eased progress.
/// Every curve returns exactly 0 at p = 0 and exactly 1 at p = 1.
public enum Easing: Sendable, Equatable {
    case linear
    case easeIn
    case easeOut
    case easeInOut
    case sineInOut
    /// Overshoots past the target, then settles. `s` ≈ 1.7 is a classic "back" ease.
    case backOut(Double)
    /// Damped oscillation that settles on the target. `damping` ≈ 5...9, `bounces` = visible wobbles.
    case spring(damping: Double, bounces: Double)
    /// Stays at the start value, jumps at the very end.
    case hold

    public static let springy = Easing.spring(damping: 6, bounces: 1.6)
    public static let bouncy = Easing.spring(damping: 4.5, bounces: 2.5)
    public static let pop = Easing.backOut(1.9)

    public func apply(_ progress: Double) -> Double {
        let p = min(max(progress, 0), 1)
        if p == 0 { return 0 }
        if p == 1 { return 1 }
        switch self {
        case .linear:
            return p
        case .easeIn:
            return p * p * p
        case .easeOut:
            let q = 1 - p
            return 1 - q * q * q
        case .easeInOut:
            return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
        case .sineInOut:
            return -(cos(.pi * p) - 1) / 2
        case .backOut(let s):
            let q = p - 1
            return 1 + (s + 1) * q * q * q + s * q * q
        case .spring(let damping, let bounces):
            let omega = bounces * 2 * .pi
            return 1 - exp(-damping * p) * cos(omega * p)
        case .hold:
            return 0
        }
    }
}

/// Small deterministic RNG (SplitMix64) so animations and behavior are reproducible in tests.
public struct SeededRNG: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Deterministic hash → 0...1, used to give props stable pseudo-random variation without state.
@inline(__always)
public func hashUnit(_ a: Int, _ b: Int = 0) -> Double {
    var x = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663))
    x = (x ^ (x >> 33)) &* 0xff51afd7ed558ccd
    x = (x ^ (x >> 33)) &* 0xc4ceb9fe1a85ec53
    x ^= x >> 33
    return Double(x % 10_000) / 10_000
}
