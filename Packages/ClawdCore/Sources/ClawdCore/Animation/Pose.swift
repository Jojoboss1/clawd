import Foundation

/// Every animatable channel of the rig. All values are *deltas from neutral*, so the neutral pose is all zeros
/// and layers (idle life, emotion clip, thinking, drag) simply add together.
///
/// Units: design units are the STL's millimetres (Clawd is 66 × 52), y points up.
public enum Channel: Int, CaseIterable, Sendable {
    // Whole body (pivot = centre of the feet)
    case bodyX, bodyY            // design units
    case squashX, squashY        // scale delta (0.1 = +10 %)
    case rotation                // degrees, positive = counter-clockwise
    case turn                    // fraction of a full horizontal spin (twirl)
    case tint                    // 0...1 towards angry red
    // Eyes
    case gazeX, gazeY            // design units the pupils shift
    case lidL, lidR              // 0 open ... 1 closed
    case eyeScaleL, eyeScaleR    // uniform scale delta
    case eyeStretchL, eyeStretchR // extra vertical scale delta
    // Face extras (hidden at rest)
    case browAngle               // degrees, positive = worried (inner ends up)
    case browOpacity
    case browY
    case mouthSmile              // -1 frown ... 1 smile
    case mouthOpen               // 0...1
    case mouthWidth              // design units added to the base width
    case mouthOpacity
    case blush                   // 0...1
    // Limbs
    case armL, armR              // degrees raised (0 hanging, 90 out sideways, 160 straight up)
    case armScaleL, armScaleR    // scale delta ("muscles")
    case leg0, leg1, leg2, leg3  // lift in design units, left to right
}

public struct Pose: Sendable, Equatable {
    public var values: [Double]

    public init() { values = Array(repeating: 0, count: Channel.allCases.count) }

    public static let neutral = Pose()

    public subscript(_ c: Channel) -> Double {
        get { values[c.rawValue] }
        set { values[c.rawValue] = newValue }
    }

    public static func + (lhs: Pose, rhs: Pose) -> Pose {
        var out = lhs
        for i in out.values.indices { out.values[i] += rhs.values[i] }
        return out
    }

    public static func += (lhs: inout Pose, rhs: Pose) { lhs = lhs + rhs }

    public func scaled(by k: Double) -> Pose {
        var out = self
        for i in out.values.indices { out.values[i] *= k }
        return out
    }

    public var isFinite: Bool { values.allSatisfy(\.isFinite) }

    public func isApproximatelyNeutral(tolerance: Double = 1e-6) -> Bool {
        values.allSatisfy { abs($0) <= tolerance }
    }
}

/// Discrete eye shapes. The renderer cross-fades from `.normal` into the style by an amount 0...1.
public enum EyeStyle: String, Sendable, CaseIterable {
    case normal      // the classic tall rounded rectangles
    case happy       // ^ ^
    case closed      // gentle closed curves (sleep, content)
    case squeeze     // > <
    case heart
    case spiral
    case wide        // big round surprised eyes with two catchlights
    case star
    case dot         // tiny dots (deflated / dazed)
}
