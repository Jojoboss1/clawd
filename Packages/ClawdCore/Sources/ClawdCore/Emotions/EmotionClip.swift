import Foundation

/// A short, declarative animation. Everything is a pure function of clip time, so clips can be blended,
/// interrupted, unit-tested and rendered into a contact sheet.
public struct EmotionClip: Sendable {
    public let emotion: Emotion
    public let duration: Double
    public private(set) var tracks: [Track] = []
    public private(set) var oscillators: [Oscillator] = []
    public private(set) var eyeSegments: [EyeSegment] = []
    public private(set) var propEvents: [PropEvent] = []

    public init(_ emotion: Emotion, duration: Double) {
        self.emotion = emotion
        self.duration = duration
    }

    // MARK: Sampling

    public func pose(at t: Double) -> Pose {
        var pose = Pose()
        for track in tracks { pose[track.channel] += track.value(at: t) }
        for osc in oscillators { pose[osc.channel] += osc.value(at: t) }
        return pose
    }

    /// The special eye style active at `t` and how strongly (0 = normal eyes).
    public func eyes(at t: Double) -> (style: EyeStyle, amount: Double) {
        for seg in eyeSegments where t > seg.start && t < seg.end {
            return (seg.style, seg.amount(at: t))
        }
        return (.normal, 0)
    }

    public func props(at t: Double) -> [PropInstance] {
        propEvents.compactMap { $0.instance(at: t) }
    }

    // MARK: Building

    mutating func k(_ channel: Channel, _ keys: Key...) {
        tracks.append(Track(channel, keys))
    }

    /// Same keys on several channels.
    mutating func k(_ channels: [Channel], _ keys: Key...) {
        for c in channels { tracks.append(Track(c, keys)) }
    }

    /// Volume-preserving squash: positive `amount` = squashed down, negative = stretched up.
    mutating func squash(_ keys: Key...) {
        tracks.append(Track(.squashY, keys.map { Key($0.t, -$0.v, $0.ease) }))
        tracks.append(Track(.squashX, keys.map { Key($0.t, $0.v * 0.55, $0.ease) }))
    }

    mutating func osc(_ channel: Channel, amp: Double, hz: Double, from: Double, to: Double, phase: Double = 0,
                      fade: Double = 0.15) {
        oscillators.append(Oscillator(channel, amplitude: amp, hz: hz, from: from, to: to, phase: phase, fade: fade))
    }

    mutating func eye(_ style: EyeStyle, _ start: Double, _ end: Double, fade: Double = 0.12) {
        eyeSegments.append(EyeSegment(style, start, end, fade: fade))
    }

    mutating func prop(_ event: PropEvent) {
        propEvents.append(event)
    }

    /// Mouth shape held between `from` and `to`, easing in/out over `ramp` seconds.
    mutating func mouth(smile: Double, open: Double = 0, width: Double = 0, from: Double, to: Double,
                        ramp: Double = 0.18) {
        let a = from, b = from + ramp, c = to - ramp, d = to
        k(.mouthOpacity, Key(a, 0), Key(b, 1), Key(c, 1), Key(d, 0))
        k(.mouthSmile, Key(a, 0), Key(b, smile), Key(c, smile), Key(d, 0))
        if open != 0 { k(.mouthOpen, Key(a, 0), Key(b, open), Key(c, open), Key(d, 0)) }
        if width != 0 { k(.mouthWidth, Key(a, 0), Key(b, width), Key(c, width), Key(d, 0)) }
    }

    /// Hold a channel at `value` between `from` and `to` with soft ramps.
    mutating func hold(_ channels: [Channel], _ value: Double, from: Double, to: Double, ramp: Double = 0.2,
                       ease: Easing = .easeInOut) {
        for c in channels {
            tracks.append(Track(c, [Key(from, 0), Key(from + ramp, value, ease), Key(to - ramp, value),
                                    Key(to, 0, .easeInOut)]))
        }
    }

    mutating func hold(_ channel: Channel, _ value: Double, from: Double, to: Double, ramp: Double = 0.2,
                       ease: Easing = .easeInOut) {
        hold([channel], value, from: from, to: to, ramp: ramp, ease: ease)
    }
}
