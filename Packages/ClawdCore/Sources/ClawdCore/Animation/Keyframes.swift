import Foundation

/// One keyframe: at time `t` the channel reaches `v`, arriving with `ease`.
public struct Key: Sendable, Equatable {
    public var t: Double
    public var v: Double
    public var ease: Easing
    public init(_ t: Double, _ v: Double, _ ease: Easing = .easeInOut) {
        self.t = t
        self.v = v
        self.ease = ease
    }
}

public struct Track: Sendable {
    public var channel: Channel
    public var keys: [Key]

    public init(_ channel: Channel, _ keys: [Key]) {
        self.channel = channel
        self.keys = keys.sorted { $0.t < $1.t }
    }

    public func value(at t: Double) -> Double {
        guard let first = keys.first else { return 0 }
        if t <= first.t { return first.v }
        for i in 1..<keys.count {
            let b = keys[i]
            if t <= b.t {
                let a = keys[i - 1]
                let span = b.t - a.t
                let p = span > 0 ? (t - a.t) / span : 1
                return a.v + (b.v - a.v) * b.ease.apply(p)
            }
        }
        return keys[keys.count - 1].v
    }
}

/// A sine wiggle on a channel with a smooth fade in/out, e.g. giggling, shivering, dancing.
public struct Oscillator: Sendable {
    public var channel: Channel
    public var amplitude: Double
    public var frequency: Double // Hz
    public var phase: Double     // radians
    public var start: Double
    public var end: Double
    public var fade: Double

    public init(_ channel: Channel, amplitude: Double, hz: Double, from start: Double, to end: Double,
                phase: Double = 0, fade: Double = 0.15) {
        self.channel = channel
        self.amplitude = amplitude
        self.frequency = hz
        self.phase = phase
        self.start = start
        self.end = end
        self.fade = fade
    }

    public func value(at t: Double) -> Double {
        guard t > start, t < end else { return 0 }
        let env = min(1, (t - start) / max(fade, 1e-6), (end - t) / max(fade, 1e-6))
        return amplitude * env * sin(2 * .pi * frequency * (t - start) + phase)
    }
}

/// A span during which the eyes take a special shape.
public struct EyeSegment: Sendable {
    public var style: EyeStyle
    public var start: Double
    public var end: Double
    public var fade: Double
    public init(_ style: EyeStyle, _ start: Double, _ end: Double, fade: Double = 0.12) {
        self.style = style
        self.start = start
        self.end = end
        self.fade = fade
    }

    public func amount(at t: Double) -> Double {
        guard t > start, t < end else { return 0 }
        let a = min(1, (t - start) / max(fade, 1e-6), (end - t) / max(fade, 1e-6))
        return Easing.sineInOut.apply(a)
    }
}
