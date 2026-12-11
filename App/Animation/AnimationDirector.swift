import Foundation
import Observation
import CoreGraphics
import ClawdCore

/// A critically damped spring, evaluated analytically so any frame is a pure function of time.
struct SpringPoint {
    var p0 = CGPoint.zero
    var v0 = CGVector.zero
    var t0 = 0.0
    var target = CGPoint.zero
    var omega = 11.0

    func value(at t: Double) -> CGPoint {
        let dt = max(0, t - t0), e = exp(-omega * dt)
        let ax = p0.x - target.x, ay = p0.y - target.y
        let bx = v0.dx + omega * ax, by = v0.dy + omega * ay
        return CGPoint(x: target.x + (ax + bx * dt) * e, y: target.y + (ay + by * dt) * e)
    }

    func velocity(at t: Double) -> CGVector {
        let dt = max(0, t - t0), e = exp(-omega * dt)
        let ax = p0.x - target.x, ay = p0.y - target.y
        let bx = v0.dx + omega * ax, by = v0.dy + omega * ay
        return CGVector(dx: (bx - omega * (ax + bx * dt)) * e, dy: (by - omega * (ay + by * dt)) * e)
    }

    mutating func retarget(_ newTarget: CGPoint, at t: Double) {
        p0 = value(at: t); v0 = velocity(at: t); t0 = t; target = newTarget
    }

    mutating func jump(to point: CGPoint, at t: Double) {
        p0 = point; v0 = .zero; t0 = t; target = point
    }

    var settleTime: Double { t0 + 0.75 }
}

/// Turns Clawd's behaviour mode plus idle life (blinks, gaze, breathing-friendly fades) into one pose per frame.
/// Frames are computed on demand from stored start times, so the timeline can pause whenever nothing moves.
@Observable
final class AnimationDirector {
    /// The stage view pauses its timeline when this is false (near-zero CPU when Clawd is just standing there).
    private(set) var isAnimating = false
    private(set) var frameInterval: Double = 1.0 / 60
    /// Bumped to redraw a paused stage after a state change.
    private(set) var revision = 0

    @ObservationIgnored var reduceMotion = false { didSet { invalidate() } }
    /// Usage is above 90 %: droopy eyelids.
    @ObservationIgnored var tired = false { didSet { if tired != oldValue { invalidate() } } }
    /// +1 when the thought bubble sits to the right of Clawd, -1 to the left.
    @ObservationIgnored var bubbleSide: Double = 1
    /// The live view: told to redraw, start or stop its display link, or change rate.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private(set) var mode: BehaviorMode = .idle

    @ObservationIgnored private var clip: EmotionClip?
    @ObservationIgnored private var clipStart = 0.0
    @ObservationIgnored private var outgoing: (clip: EmotionClip, start: Double, fadeStart: Double)?
    @ObservationIgnored private var thinking: (kind: ThoughtKind, start: Double, end: Double?)?
    @ObservationIgnored private var sleep: (start: Double, end: Double?)?
    @ObservationIgnored private var drag: (start: Double, end: Double?)?
    @ObservationIgnored private var dragVelocity = CGVector.zero
    @ObservationIgnored private var dragVelocityAt = 0.0
    @ObservationIgnored private var dragSpeedPeak = 0.0

    @ObservationIgnored private var blinkStart = -100.0
    @ObservationIgnored private var blinkDouble = false
    @ObservationIgnored private var nextBlinkAt = AnimationDirector.now + 2
    @ObservationIgnored private var gaze = SpringPoint()
    @ObservationIgnored private var lastMouseAt = -100.0
    @ObservationIgnored private var nextLookAroundAt = AnimationDirector.now + 8
    @ObservationIgnored private var wakeTask: Task<Void, Never>?

    static var now: Double { Date().timeIntervalSinceReferenceDate }

    init() {}

    // MARK: - Inputs

    func setMode(_ new: BehaviorMode) {
        let t = Self.now
        let old = mode
        guard new != old else { return }
        mode = new

        // Emotion clip in, out or replaced.
        if case let .emoting(e, start) = new {
            if let clip, case let .emoting(oe, os) = old, oe != e || os != start {
                outgoing = (clip, clipStart, t)
            }
            clip = EmotionCatalog.clip(for: e)
            clipStart = start
        } else if let c = clip {
            if case let .emoting(e, start) = old, t < start + e.duration - 0.03 {
                outgoing = (c, clipStart, t)  // interrupted: blend out instead of snapping
            }
            clip = nil
        }

        if case let .thinking(kind, _) = new {
            if let th = thinking, th.end == nil { thinking = (kind, th.start, nil) } else { thinking = (kind, t, nil) }
        } else if let th = thinking, th.end == nil {
            thinking = (th.kind, th.start, t)
        }

        if case .sleeping = new {
            if sleep == nil || sleep?.end != nil { sleep = (t, nil) }
        } else if let s = sleep, s.end == nil {
            sleep = (s.start, t)
            nextBlinkAt = t + 0.6
        }

        if new == .dragging {
            drag = (t, nil); dragVelocity = .zero; dragSpeedPeak = 0
        } else if let d = drag, d.end == nil {
            drag = (d.start, t)
        }
        invalidate()
    }

    /// Mouse anywhere on screen, and the point between Clawd's eyes, both in screen coordinates (y up).
    func mouseMoved(to mouse: CGPoint, eyes: CGPoint) {
        let t = Self.now
        lastMouseAt = t
        let dx = mouse.x - eyes.x, dy = mouse.y - eyes.y
        let d = hypot(dx, dy)
        var target = CGPoint.zero
        if d > 1 {
            let m = min(1, d / 260)
            target = CGPoint(x: dx / d * 2.3 * m, y: dy / d * 1.7 * m)
        }
        guard hypot(target.x - gaze.target.x, target.y - gaze.target.y) > 0.16 else { return }
        if reduceMotion { gaze.jump(to: target, at: t) } else { gaze.retarget(target, at: t) }
        invalidate()
    }

    func dragMoved(velocity: CGVector) {
        dragVelocity = velocity
        dragVelocityAt = Self.now
        dragSpeedPeak = max(dragSpeedPeak * 0.9, hypot(velocity.dx, velocity.dy))
    }

    // MARK: - Frames

    func frame(at t: Double) -> RenderFrame {
        var pose = Pose()
        var style = EyeStyle.normal
        var amount = 0.0
        var props: [PropInstance] = []
        var emotionWeight = 0.0

        if let clip {
            let ct = t - clipStart
            pose += clip.pose(at: ct)
            (style, amount) = clip.eyes(at: ct)
            props += clip.props(at: ct)
            emotionWeight = 1
        }
        if let o = outgoing {
            let w = 1 - smooth((t - o.fadeStart) / 0.22)
            if w > 0 {
                let ct = t - o.start
                pose += o.clip.pose(at: ct).scaled(by: w)
                let eyes = o.clip.eyes(at: ct)
                if amount < 0.01, eyes.amount > 0 { style = eyes.style; amount = eyes.amount * w }
                props += o.clip.props(at: ct).map { var p = $0; p.alpha *= w; return p }
                emotionWeight = max(emotionWeight, w)
            }
        }
        let calm = 1 - emotionWeight

        // Gaze follows the mouse (or idle look-arounds); emotions mostly take over the eyes.
        var g = gaze.value(at: t)
        if let th = thinking {
            let w = layerWeight(th.start, th.end, t, fadeIn: 0.35, fadeOut: 0.3)
            if w > 0 {
                let (tp, tg) = thinkingPose(th.kind, dt: t - th.start)
                pose += tp.scaled(by: w)
                g = CGPoint(x: g.x + (tg.x - g.x) * w * 0.9, y: g.y + (tg.y - g.y) * w * 0.9)
            }
        }
        pose[.gazeX] += g.x * (0.3 + 0.7 * calm)
        pose[.gazeY] += g.y * (0.3 + 0.7 * calm)

        // Blinks and tiredness.
        let b = blink(at: t)
        pose[.lidL] += b
        pose[.lidR] += b
        if tired {
            pose[.lidL] += 0.3 * calm
            pose[.lidR] += 0.3 * calm
        }

        // Sleep: slumped, eyes closed, a stream of z's.
        if let s = sleep {
            let w = layerWeight(s.start, s.end, t, fadeIn: 0.6, fadeOut: 0.35)
            if w > 0 {
                pose[.squashY] -= 0.03 * w
                pose[.squashX] += 0.015 * w
                pose[.gazeY] -= pose[.gazeY] * w
                pose[.gazeX] -= pose[.gazeX] * w
                pose[.rotation] += 2.5 * w
                if amount < w { style = .closed; amount = w }
                props += sleepZs(dt: t - s.start, weight: s.end == nil ? 1 : w)
            }
        }

        // Being carried around: swing like a pendulum, flail, mouth open.
        if let d = drag {
            let w = layerWeight(d.start, d.end, t, fadeIn: 0.12, fadeOut: 0.28)
            if w > 0 {
                let decay = exp(-(t - dragVelocityAt) * 6)
                let vx = dragVelocity.dx * decay
                let tilt = max(-24, min(24, -vx * 0.014))
                pose[.rotation] += tilt * w
                pose[.bodyX] += sin(tilt * .pi / 180) * 36 * w
                pose[.squashY] += 0.06 * w
                pose[.squashX] -= 0.03 * w
                pose[.armL] += (42 + 14 * sin(t * 15)) * w
                pose[.armR] += (42 + 14 * sin(t * 15 + 1.4)) * w
                for (i, c) in [Channel.leg0, .leg1, .leg2, .leg3].enumerated() {
                    pose[c] += 1.6 * max(0, sin(t * 17 + Double(i) * 1.7)) * w
                }
                pose[.mouthOpacity] += w
                pose[.mouthOpen] += 0.4 * w
                pose[.mouthSmile] += 0.3 * w
                if dragSpeedPeak > 1100, amount < w { style = .wide; amount = w * 0.9 }
            }
        }

        if reduceMotion {
            for c in [Channel.bodyX, .bodyY, .rotation, .squashX, .squashY] { pose[c] *= 0.25 }
            pose[.turn] = 0
        }
        pose[.lidL] = min(1, max(0, pose[.lidL]))
        pose[.lidR] = min(1, max(0, pose[.lidR]))
        return RenderFrame(pose: pose, eyeStyle: style, eyeAmount: amount, props: props, time: t)
    }

    /// The pose right now, for hit testing and anchoring the bubble.
    var currentPose: Pose { frame(at: Self.now).pose }

    // MARK: - Layers

    private func thinkingPose(_ kind: ThoughtKind, dt: Double) -> (Pose, CGPoint) {
        var p = Pose()
        let side = bubbleSide
        var gaze = CGPoint(x: 1.6 * side, y: 1.5)
        p[.rotation] = 1.6 * sin(dt * 2 * .pi * 0.22)
        switch kind {
        case .musing:
            p[.lidL] = 0.2; p[.lidR] = 0.2
            p[side > 0 ? .armR : .armL] = 22 + 5 * sin(dt * 1.3)
            gaze.y = 1.7
        case let .activity(_, category):
            switch category {
            case .thinking:
                gaze.y += 0.35 * sin(dt * 0.9)
                p[.leg3] = 1.1 * pow(max(0, sin(dt * 2 * .pi * 1.5)), 3)
            case .reading:
                gaze = CGPoint(x: 1.3 * sin(dt * 2 * .pi * 0.45) + 0.4 * side, y: 0.5)
                p[.lidL] = 0.12; p[.lidR] = 0.12
            case .editing:
                p[.leg0] = 1.3 * max(0, sin(dt * 2 * .pi * 2))
                p[.leg3] = 1.3 * max(0, sin(dt * 2 * .pi * 2 + .pi))
                p[.armL] = 8 + 10 * max(0, sin(dt * 2 * .pi * 2))
                p[.armR] = 8 + 10 * max(0, sin(dt * 2 * .pi * 2 + .pi))
                gaze = CGPoint(x: 0.4 * side, y: -0.6)
            case .running:
                p[.bodyY] = 1.1 * abs(sin(dt * 2 * .pi * 1.3))
                p[.squashY] = 0.015 * sin(dt * 2 * .pi * 2.6)
                gaze.y = 1.0
            case .searching:
                gaze = CGPoint(x: 1.9 * tanh(4 * sin(dt * 2 * .pi * 0.32)), y: 0.4 + 0.3 * sin(dt * 1.7))
                p[.rotation] += 2.5 * tanh(4 * sin(dt * 2 * .pi * 0.32))
            case .subagents:
                p[.armL] = 22 + 16 * sin(dt * 2 * .pi * 0.9)
                p[.armR] = 22 + 16 * sin(dt * 2 * .pi * 0.9 + .pi)
                p[.bodyY] = 0.6 * abs(sin(dt * 2 * .pi * 0.9))
            }
        }
        return (p, gaze)
    }

    private func sleepZs(dt: Double, weight: Double) -> [PropInstance] {
        let period = 1.7, life = 3.6, delay = 1.0
        guard dt > delay else { return [] }
        var out: [PropInstance] = []
        let newest = Int(floor((dt - delay) / period))
        for i in max(0, newest - 3)...newest {
            let age = dt - delay - Double(i) * period
            guard age >= 0, age <= life else { continue }
            let u = age / life
            let alpha = min(1, age / 0.45) * min(1, (life - age) / 0.9) * weight
            out.append(PropInstance(kind: .z, x: 17 + 11 * u + sin(age * 2.1 + Double(i)) * 1.8, y: 29 + 27 * u,
                                    size: 4 + 4 * u, scale: 1, alpha: alpha, rotation: -14 + 10 * sin(age * 1.3),
                                    space: .world, progress: u, age: age, seed: i))
        }
        return out
    }

    /// Frames are only needed while the lids actually move.
    private var blinkEnd: Double { blinkStart + (blinkDouble ? 0.38 : 0.17) }

    private func blink(at t: Double) -> Double {
        func pulse(_ x: Double) -> Double {
            guard x >= 0, x <= 0.16 else { return 0 }
            if x < 0.065 { let u = x / 0.065; return u * u }
            if x < 0.085 { return 1 }
            let u = (x - 0.085) / 0.075
            return 1 - (1 - (1 - u) * (1 - u))
        }
        let d = t - blinkStart
        return max(pulse(d), blinkDouble ? pulse(d - 0.21) : 0)
    }

    private func layerWeight(_ start: Double, _ end: Double?, _ t: Double, fadeIn: Double, fadeOut: Double) -> Double {
        var w = smooth((t - start) / fadeIn)
        if let end { w = min(w, 1 - smooth((t - end) / fadeOut)) }
        return w
    }

    private func smooth(_ x: Double) -> Double {
        let u = min(1, max(0, x))
        return u * u * (3 - 2 * u)
    }

    // MARK: - Scheduling

    /// Recompute whether the stage needs continuous frames, and when to wake up next.
    private func invalidate() {
        let t = Self.now
        if let o = outgoing, t - o.fadeStart > 0.25 { outgoing = nil }
        if let th = thinking, let end = th.end, t - end > 0.35 { thinking = nil }
        if let s = sleep, let end = s.end, t - end > 0.4 { sleep = nil }
        if let d = drag, let end = d.end, t - end > 0.32 { drag = nil }

        let (animating, interval) = needsFrames(at: t)
        if animating != isAnimating { isAnimating = animating }
        if interval != frameInterval { frameInterval = interval }
        if !animating { revision &+= 1 }
        onChange?()
        scheduleWake(t)
    }

    private func needsFrames(at t: Double) -> (Bool, Double) {
        let fast = 1.0 / 60
        if clip != nil || outgoing != nil { return (true, fast) }
        if let d = drag { return (true, d.end == nil ? fast : fast) }
        if let th = thinking {
            if th.end != nil || t - th.start < 0.4 { return (true, fast) }
            if !reduceMotion { return (true, 1.0 / 30) }
        }
        if let s = sleep {
            if s.end != nil || t - s.start < 0.7 { return (true, fast) }
            if !reduceMotion { return (true, 1.0 / 15) }
        }
        if t < blinkEnd { return (true, fast) }
        if t < gaze.settleTime { return (true, 1.0 / 30) }
        return (false, fast)
    }

    private func scheduleWake(_ t: Double) {
        var next = min(nextBlinkAt, nextLookAroundAt)
        if t < blinkEnd { next = min(next, blinkEnd + 0.02) }
        if t < gaze.settleTime { next = min(next, gaze.settleTime + 0.01) }
        if let o = outgoing { next = min(next, o.fadeStart + 0.26) }
        // Only deadlines still ahead: one that has passed would wake us every 10 ms.
        if let th = thinking {
            let at = th.end.map { $0 + 0.36 } ?? th.start + 0.41
            if at > t { next = min(next, at) }
        }
        if let s = sleep {
            let at = s.end.map { $0 + 0.41 } ?? s.start + 0.71
            if at > t { next = min(next, at) }
        }
        if let d = drag, let end = d.end { next = min(next, end + 0.33) }
        wakeTask?.cancel()
        let delay = max(0.01, next - t)
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.wake()
        }
    }

    private func wake() {
        let t = Self.now
        if t >= nextBlinkAt {
            if sleep?.end == nil && sleep != nil {
                // no blinking while asleep
            } else {
                blinkStart = t
                blinkDouble = Double.random(in: 0...1) < 0.16
            }
            nextBlinkAt = t + Double.random(in: 2.4...6.0)
        }
        if t >= nextLookAroundAt {
            if mode == .idle, t - lastMouseAt > 7 {
                let target = Bool.random()
                    ? CGPoint.zero
                    : CGPoint(x: Double.random(in: -1.9...1.9), y: Double.random(in: -0.8...1.2))
                if reduceMotion { gaze.jump(to: target, at: t) } else { gaze.retarget(target, at: t) }
            }
            nextLookAroundAt = t + Double.random(in: 4.5...11)
        }
        invalidate()
    }
}
