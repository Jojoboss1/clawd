import Foundation

/// Little things that appear around Clawd during emotions.
public enum PropKind: Sendable, Equatable {
    case heart
    case note
    case note2
    case question
    case exclamation
    case sparkle
    case star
    case sweat
    case tear
    case confetti(Int)  // colour index
    case cookie
    case crumb
    case puff
    case flag
    case sunglasses
    case text(String)
    case glint
    case z
}

/// Whether a prop follows the body (squash, jump, tilt) or stays in the world around Clawd.
public enum PropSpace: Sendable, Equatable {
    case world
    case body
}

public enum PropMotion: Sendable, Equatable {
    /// Pops in with overshoot, stays, fades at the end.
    case pop
    /// Rises by `dy` (and drifts `dx`) with a sideways wobble, fading out.
    case floatUp(dx: Double, dy: Double, wobble: Double)
    /// Thrown: initial velocity (units/s), gravity (units/s²), spin (deg/s).
    case ballistic(vx: Double, vy: Double, gravity: Double, spin: Double)
    /// Circles the origin on an ellipse.
    case orbit(radius: Double, turns: Double, squash: Double, phase: Double)
    /// Moves by (dx, dy), accelerating.
    case slide(dx: Double, dy: Double)
    /// Drops in from `from` units above with a bounce, holds, then lifts away at the end.
    case dropIn(from: Double)
    /// Rises by `dy` quickly, then holds.
    case rise(dy: Double)
    /// Bobs gently in place.
    case bob(amplitude: Double)
}

public struct PropEvent: Sendable, Equatable {
    public var kind: PropKind
    public var start: Double
    public var life: Double
    public var x: Double
    public var y: Double
    public var size: Double        // design units (≈ glyph height)
    public var space: PropSpace
    public var motion: PropMotion
    public var rotation: Double    // degrees
    public var seed: Int

    public init(_ kind: PropKind, at start: Double, life: Double, x: Double, y: Double, size: Double = 6,
                space: PropSpace = .world, motion: PropMotion = .pop, rotation: Double = 0, seed: Int = 0) {
        self.kind = kind
        self.start = start
        self.life = life
        self.x = x
        self.y = y
        self.size = size
        self.space = space
        self.motion = motion
        self.rotation = rotation
        self.seed = seed
    }

    /// Pure function of time: where the prop is and how it looks at clip time `t`.
    public func instance(at t: Double) -> PropInstance? {
        let local = t - start
        guard local >= 0, local <= life else { return nil }
        let p = local / life
        var px = x, py = y, scale = 1.0, alpha = 1.0, rot = rotation
        let fadeIn = min(1, local / 0.12)
        let fadeOut = min(1, (life - local) / 0.25)

        switch motion {
        case .pop:
            scale = Easing.pop.apply(min(1, local / 0.28))
            alpha = fadeOut
        case let .floatUp(dx, dy, wobble):
            let e = Easing.easeOut.apply(p)
            px += dx * e + wobble * sin(local * 2 * .pi * 1.3 + Double(seed))
            py += dy * e
            scale = Easing.pop.apply(min(1, local / 0.3))
            alpha = min(fadeIn, p < 0.6 ? 1 : (1 - p) / 0.4)
        case let .ballistic(vx, vy, gravity, spin):
            px += vx * local
            py += vy * local - 0.5 * gravity * local * local
            rot += spin * local
            alpha = fadeOut
            scale = min(1, local / 0.08)
        case let .orbit(radius, turns, squash, phase):
            let a = 2 * .pi * turns * p + phase
            px += radius * cos(a)
            py += radius * squash * sin(a)
            scale = 0.8 + 0.25 * sin(a)
            alpha = min(fadeIn, fadeOut)
            rot += local * 180
        case let .slide(dx, dy):
            let e = Easing.easeIn.apply(p)
            px += dx * e
            py += dy * e
            alpha = min(fadeIn, fadeOut)
        case let .dropIn(from):
            let inP = min(1, local / max(life * 0.28, 0.01))
            let outP = max(0, (local - life * 0.82) / max(life * 0.18, 0.01))
            py += from * (1 - Easing.spring(damping: 5.5, bounces: 1.4).apply(inP))
            py += from * 0.7 * Easing.easeIn.apply(outP)
            alpha = min(1, inP * 4) * (1 - outP)
        case let .rise(dy):
            let e = Easing.easeOut.apply(min(1, local / 0.35))
            py += dy * e
            alpha = min(fadeIn, fadeOut)
        case let .bob(amplitude):
            py += amplitude * sin(local * 2 * .pi * 1.2)
            scale = Easing.pop.apply(min(1, local / 0.25))
            alpha = fadeOut
        }
        return PropInstance(kind: kind, x: px, y: py, size: size, scale: scale, alpha: max(0, min(1, alpha)),
                            rotation: rot, space: space, progress: p, age: local, seed: seed)
    }
}

/// A prop resolved at one moment, ready to draw.
public struct PropInstance: Sendable, Equatable {
    public var kind: PropKind
    public var x: Double
    public var y: Double
    public var size: Double
    public var scale: Double
    public var alpha: Double
    public var rotation: Double
    public var space: PropSpace
    public var progress: Double
    public var age: Double
    public var seed: Int

    public init(kind: PropKind, x: Double, y: Double, size: Double, scale: Double, alpha: Double,
                rotation: Double, space: PropSpace, progress: Double, age: Double, seed: Int) {
        self.kind = kind
        self.x = x
        self.y = y
        self.size = size
        self.scale = scale
        self.alpha = alpha
        self.rotation = rotation
        self.space = space
        self.progress = progress
        self.age = age
        self.seed = seed
    }
}
