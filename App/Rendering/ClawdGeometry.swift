import CoreGraphics
import SwiftUI
import ClawdCore

/// Clawd's proportions, taken from the 3D-print STL (an 11 × 8 pixel grid, 66 × 52 mm) and rounded off.
/// Design units are millimetres with y pointing up and (0, 0) at the centre of the model.
enum ClawdGeometry {
    /// The area a stage view shows: room for jumps, props and the ground shadow around the 66 × 52 body.
    static let stage = CGRect(x: -62, y: -34, width: 124, height: 124)
    static let feetY: CGFloat = -26

    static let body = CGRect(x: -27, y: -13, width: 54, height: 39)
    static let bodyTopRadius: CGFloat = 11.5
    static let bodyBottomRadius: CGFloat = 6

    static let legXs: [CGFloat] = [-27, -15, 9, 21]
    static let legWidth: CGFloat = 6
    /// Legs reach up under the body so the joins stay seamless.
    static let legTop: CGFloat = -5
    static let legRadius: CGFloat = 3

    /// Right arm (left is mirrored). The inner 4 units hide under the body.
    static let armRect = CGRect(x: 23, y: 0, width: 10, height: 13)
    static let armPivot = CGPoint(x: 26, y: 12.5)
    static let armRadius: CGFloat = 3.3

    static let eyeCenterL = CGPoint(x: -17.5, y: 9.6)
    static let eyeCenterR = CGPoint(x: 17.5, y: 9.6)
    static let eyeSize = CGSize(width: 5.9, height: 7.6)
    static let mouthCenter = CGPoint(x: 0, y: 3.2)
    static let browY: CGFloat = 16.6
    static let blushL = CGPoint(x: -19.5, y: 3.4)
    static let blushR = CGPoint(x: 19.5, y: 3.4)
    static let headTop = CGPoint(x: 0, y: 26)

    // MARK: - Pose → transform

    /// Squash, spin, tilt and move the whole figure about the centre of its feet.
    static func bodyTransform(_ p: Pose) -> CGAffineTransform {
        let turn = cos(2 * .pi * p[.turn])
        let sx = (1 + p[.squashX]) * turn
        let sy = 1 + p[.squashY]
        var t = CGAffineTransform(translationX: 0, y: -feetY)
        t = t.concatenating(CGAffineTransform(scaleX: sx, y: sy))
        t = t.concatenating(CGAffineTransform(rotationAngle: p[.rotation] * .pi / 180))
        t = t.concatenating(CGAffineTransform(translationX: p[.bodyX], y: feetY + p[.bodyY]))
        return t
    }

    // MARK: - Shapes (unposed design space)

    static func bodyPath() -> Path {
        Path { p in
            p.addRoundedRect(in: body, cornerRadii: RectangleCornerRadii(
                topLeading: bodyBottomRadius, bottomLeading: bodyTopRadius,
                bottomTrailing: bodyTopRadius, topTrailing: bodyBottomRadius), style: .continuous)
        }
        // Note: in y-up space "top" of the CGRect is the bottom of the drawing, hence the swapped radii.
    }

    static func legPath(_ index: Int, lift: CGFloat) -> Path {
        let x = legXs[index]
        let bottom = feetY + max(0, lift)
        let rect = CGRect(x: x, y: bottom, width: legWidth, height: max(0.5, legTop - bottom))
        return Path { p in
            p.addRoundedRect(in: rect, cornerRadii: RectangleCornerRadii(
                topLeading: legRadius, bottomLeading: 0, bottomTrailing: 0, topTrailing: legRadius), style: .continuous)
        }
    }

    /// The right (or left) arm's rest shape, hanging down.
    static func armRestPath(right: Bool) -> Path {
        // Build the left arm in place rather than mirroring the right one: a mirror reverses the path's
        // direction, and with the non-zero fill that would cut a hole where the arm overlaps the body.
        let rect = right ? armRect : CGRect(x: -armRect.maxX, y: armRect.minY, width: armRect.width, height: armRect.height)
        return Path(roundedRect: rect, cornerRadius: armRadius, style: .continuous)
    }

    /// Raises and "flexes" an arm about its shoulder. `raise` in degrees: 0 hanging, 90 out sideways,
    /// 160 up. `scale` is the "muscle" delta.
    static func armTransform(right: Bool, raise: Double, scale: Double) -> CGAffineTransform {
        let sign: CGFloat = right ? 1 : -1
        let pivot = CGPoint(x: armPivot.x * sign, y: armPivot.y)
        var t = CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
        let k = max(0.2, 1 + scale)
        t = t.concatenating(CGAffineTransform(scaleX: 1 + (k - 1) * 0.9, y: k))
        t = t.concatenating(CGAffineTransform(rotationAngle: sign * raise * .pi / 180))
        t = t.concatenating(CGAffineTransform(translationX: pivot.x, y: pivot.y))
        return t
    }

    static func armPath(right: Bool, raise: Double, scale: Double) -> Path {
        armRestPath(right: right).applying(armTransform(right: right, raise: raise, scale: scale))
    }

    /// Every part of the silhouette. Filled with the non-zero rule they read as one shape.
    static func silhouetteParts(_ p: Pose) -> [Path] {
        var parts = [bodyPath()]
        let lifts: [Channel] = [.leg0, .leg1, .leg2, .leg3]
        for i in 0..<4 { parts.append(legPath(i, lift: p[lifts[i]])) }
        parts.append(armPath(right: false, raise: p[.armL], scale: p[.armScaleL]))
        parts.append(armPath(right: true, raise: p[.armR], scale: p[.armScaleR]))
        return parts
    }

    static func silhouette(_ p: Pose) -> Path {
        var path = Path()
        for part in silhouetteParts(p) { path.addPath(part) }
        return path
    }

    /// A true union outline, for strokes and hit testing.
    static func outline(_ p: Pose) -> Path {
        let parts = silhouetteParts(p)
        var cg = parts[0].cgPath
        for part in parts.dropFirst() { cg = cg.union(part.cgPath) }
        return Path(cg)
    }
}
