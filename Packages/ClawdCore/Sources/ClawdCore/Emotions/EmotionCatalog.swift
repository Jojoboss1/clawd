import Foundation

/// The 20 emotion clips. Coordinates are design units (Clawd spans x −33…33, y −26…26, eyes at y 6.5…13).
public enum EmotionCatalog {
    private static let clips: [Emotion: EmotionClip] = {
        var map: [Emotion: EmotionClip] = [:]
        for e in Emotion.allCases { map[e] = build(e) }
        return map
    }()

    public static func clip(for emotion: Emotion) -> EmotionClip { clips[emotion]! }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func build(_ e: Emotion) -> EmotionClip {
        switch e {
        case .wave: return wave()
        case .happyBounce: return happyBounce()
        case .giggle: return giggle()
        case .loveStruck: return loveStruck()
        case .surprised: return surprised()
        case .confused: return confused()
        case .yawn: return yawn()
        case .dizzy: return dizzy()
        case .coolShades: return coolShades()
        case .celebrate: return celebrate()
        case .worried: return worried()
        case .deflated: return deflated()
        case .grumpy: return grumpy()
        case .wink: return wink()
        case .dance: return dance()
        case .shy: return shy()
        case .sneeze: return sneeze()
        case .flex: return flex()
        case .snack: return snack()
        case .twirl: return twirl()
        }
    }

    // 1. Wave hello with one arm, happy ^ ^ eyes.
    private static func wave() -> EmotionClip {
        var c = EmotionClip(.wave, duration: 1.6)
        c.k(.armR, Key(0, 0), Key(0.22, 150, .pop), Key(0.42, 118), Key(0.62, 155), Key(0.82, 118),
            Key(1.02, 155), Key(1.22, 135), Key(1.52, 0, .easeInOut))
        c.k(.rotation, Key(0, 0), Key(0.25, 4), Key(1.2, 4), Key(1.55, 0))
        c.osc(.bodyY, amp: 0.8, hz: 2.5, from: 0.2, to: 1.3)
        c.eye(.happy, 0.12, 1.42)
        c.mouth(smile: 0.9, open: 0.35, from: 0.05, to: 1.5)
        c.hold(.blush, 0.5, from: 0.05, to: 1.55, ramp: 0.25)
        return c
    }

    // 2. Squash, two springy hops, landing squash.
    private static func happyBounce() -> EmotionClip {
        var c = EmotionClip(.happyBounce, duration: 1.4)
        c.squash(Key(0, 0), Key(0.14, 0.15, .easeOut), Key(0.26, -0.12, .easeOut), Key(0.42, 0), Key(0.53, 0.13, .easeOut),
                 Key(0.63, -0.08), Key(0.76, 0), Key(0.92, 0.09, .easeOut), Key(1.04, -0.04), Key(1.2, 0))
        c.k(.bodyY, Key(0, 0), Key(0.14, 0), Key(0.34, 14, .easeOut), Key(0.52, 0, .easeIn), Key(0.62, 0),
            Key(0.76, 8, .easeOut), Key(0.91, 0, .easeIn), Key(1.4, 0))
        c.k([.armL, .armR], Key(0, 0), Key(0.2, 60), Key(0.34, 125, .easeOut), Key(0.52, 40), Key(0.76, 105),
            Key(0.92, 30), Key(1.3, 0))
        c.k([.leg0, .leg3], Key(0.2, 0), Key(0.34, 2.5), Key(0.5, 0), Key(0.7, 0), Key(0.78, 1.5), Key(0.9, 0))
        c.eye(.happy, 0.08, 1.3)
        c.mouth(smile: 1, open: 0.5, from: 0.05, to: 1.3)
        c.hold(.blush, 0.6, from: 0.05, to: 1.35)
        return c
    }

    // 3. Fast jiggle with >< eyes and "ha" pops.
    private static func giggle() -> EmotionClip {
        var c = EmotionClip(.giggle, duration: 1.3)
        c.osc(.bodyY, amp: 1.2, hz: 7, from: 0.08, to: 1.2)
        c.osc(.rotation, amp: 2.5, hz: 3.5, from: 0.08, to: 1.2)
        c.osc(.squashY, amp: 0.03, hz: 7, from: 0.08, to: 1.2, phase: .pi / 2)
        c.eye(.squeeze, 0.06, 1.2)
        c.mouth(smile: 0.85, open: 0.55, from: 0.04, to: 1.22)
        c.hold(.blush, 0.7, from: 0.04, to: 1.25)
        c.hold([.armL, .armR], 22, from: 0.05, to: 1.2)
        c.prop(PropEvent(.text("ha"), at: 0.18, life: 0.55, x: -34, y: 18, size: 6, motion: .floatUp(dx: -3, dy: 6, wobble: 0), rotation: 12))
        c.prop(PropEvent(.text("ha"), at: 0.42, life: 0.55, x: 34, y: 22, size: 6, motion: .floatUp(dx: 3, dy: 6, wobble: 0), rotation: -12))
        c.prop(PropEvent(.text("ha!"), at: 0.7, life: 0.55, x: -28, y: 30, size: 6.5, motion: .floatUp(dx: -2, dy: 6, wobble: 0), rotation: 8))
        return c
    }

    // 4. Heart eyes, floating hearts, slow sway.
    private static func loveStruck() -> EmotionClip {
        var c = EmotionClip(.loveStruck, duration: 2.2)
        c.eye(.heart, 0.08, 2.05, fade: 0.18)
        c.osc(.eyeScaleL, amp: 0.13, hz: 2.2, from: 0.2, to: 2.0)
        c.osc(.eyeScaleR, amp: 0.13, hz: 2.2, from: 0.2, to: 2.0)
        c.osc(.rotation, amp: 4, hz: 0.9, from: 0.1, to: 2.1, fade: 0.3)
        c.hold(.blush, 0.85, from: 0.05, to: 2.15, ramp: 0.3)
        c.mouth(smile: 0.7, open: 0.15, from: 0.1, to: 2.1)
        c.hold([.armL, .armR], 28, from: 0.1, to: 2.1, ramp: 0.3)
        let hearts: [(Double, Double)] = [(0.2, -14), (0.55, 14), (0.95, -2), (1.3, -22), (1.55, 20)]
        for (i, h) in hearts.enumerated() {
            c.prop(PropEvent(.heart, at: h.0, life: 1.05, x: h.1, y: 30, size: 6.5 - Double(i % 2),
                             motion: .floatUp(dx: h.1 > 0 ? 4 : -4, dy: 22, wobble: 2.5), seed: i))
        }
        return c
    }

    // 5. Squash, then a tall startled stretch, wide eyes, "!", arms fly up.
    private static func surprised() -> EmotionClip {
        var c = EmotionClip(.surprised, duration: 1.2)
        c.squash(Key(0, 0), Key(0.08, 0.12, .easeOut), Key(0.22, -0.16, .pop), Key(0.75, -0.1), Key(1.1, 0))
        c.k(.bodyY, Key(0, 0), Key(0.08, 0), Key(0.22, 4, .easeOut), Key(0.45, 0, .easeIn), Key(1.2, 0))
        c.k([.armL, .armR], Key(0, 0), Key(0.22, 105, .pop), Key(0.8, 95), Key(1.15, 0))
        c.eye(.wide, 0.1, 1.05)
        c.mouth(smile: 0, open: 0.7, width: -2.5, from: 0.08, to: 1.05)
        c.hold(.browOpacity, 1, from: 0.08, to: 1.05, ramp: 0.12)
        c.hold(.browY, 2, from: 0.08, to: 1.05, ramp: 0.12)
        c.hold(.browAngle, 10, from: 0.08, to: 1.05, ramp: 0.12)
        c.prop(PropEvent(.exclamation, at: 0.14, life: 0.85, x: 0, y: 38, size: 10))
        return c
    }

    // 6. Head tilt, one small eye, a bobbing "?".
    private static func confused() -> EmotionClip {
        var c = EmotionClip(.confused, duration: 1.8)
        c.k(.rotation, Key(0, 0), Key(0.3, 9, .easeOut), Key(1.4, 9), Key(1.75, 0))
        c.hold(.eyeScaleL, -0.3, from: 0.05, to: 1.75, ramp: 0.25)
        c.hold(.eyeStretchR, 0.12, from: 0.05, to: 1.75, ramp: 0.25)
        c.hold(.gazeX, 1.6, from: 0.05, to: 1.7, ramp: 0.3)
        c.hold(.gazeY, 1.0, from: 0.05, to: 1.7, ramp: 0.3)
        c.hold(.browOpacity, 1, from: 0.1, to: 1.7)
        c.hold(.browAngle, -8, from: 0.1, to: 1.7)
        c.mouth(smile: -0.25, width: -1, from: 0.1, to: 1.7)
        c.osc(.mouthSmile, amp: 0.35, hz: 2, from: 0.3, to: 1.5)
        c.prop(PropEvent(.question, at: 0.2, life: 1.45, x: 22, y: 36, size: 11, motion: .bob(amplitude: 1.6)))
        return c
    }

    // 7. Big stretch, big O mouth, a tiny tear.
    private static func yawn() -> EmotionClip {
        var c = EmotionClip(.yawn, duration: 2.6)
        c.squash(Key(0, 0), Key(0.6, -0.1, .easeOut), Key(1.6, -0.12), Key(2.1, 0.04), Key(2.5, 0))
        c.k([.armL, .armR], Key(0, 0), Key(0.6, 125, .easeOut), Key(1.6, 135), Key(2.2, 0))
        c.k([.lidL, .lidR], Key(0, 0), Key(0.4, 0.55), Key(1.7, 0.82), Key(2.2, 0.3), Key(2.55, 0))
        c.k(.mouthOpacity, Key(0, 0), Key(0.3, 1), Key(2.1, 1), Key(2.4, 0))
        c.k(.mouthOpen, Key(0, 0), Key(0.4, 0.3), Key(1.0, 1), Key(1.6, 0.9), Key(2.05, 0))
        c.k(.mouthWidth, Key(0, 0), Key(0.4, -1.5), Key(2.0, -1.5), Key(2.4, 0))
        c.osc(.rotation, amp: 2, hz: 0.6, from: 0.4, to: 2.2, fade: 0.4)
        c.prop(PropEvent(.tear, at: 1.35, life: 1.0, x: 22.5, y: 7, size: 2.6, space: .body,
                         motion: .slide(dx: 0.6, dy: -3)))
        return c
    }

    // 8. Spiral eyes, wobbly orbit, stars circling.
    private static func dizzy() -> EmotionClip {
        var c = EmotionClip(.dizzy, duration: 2.0)
        c.eye(.spiral, 0.05, 1.85)
        c.osc(.bodyX, amp: 2.2, hz: 1.2, from: 0.05, to: 1.9, fade: 0.3)
        c.osc(.bodyY, amp: 1.2, hz: 1.2, from: 0.05, to: 1.9, phase: .pi / 2, fade: 0.3)
        c.osc(.rotation, amp: 6, hz: 1.2, from: 0.05, to: 1.9, fade: 0.3)
        c.mouth(smile: -0.2, from: 0.1, to: 1.85)
        c.osc(.mouthSmile, amp: 0.4, hz: 3, from: 0.2, to: 1.7)
        c.hold([.lidL, .lidR], 0.2, from: 0.05, to: 1.9)
        c.hold([.armL, .armR], 35, from: 0.05, to: 1.9, ramp: 0.3)
        for i in 0..<3 {
            c.prop(PropEvent(.star, at: 0.05, life: 1.8, x: 0, y: 34, size: 5,
                             motion: .orbit(radius: 15, turns: 2.2, squash: 0.32, phase: Double(i) * 2 * .pi / 3), seed: i))
        }
        return c
    }

    // 9. Pixel sunglasses drop on, glint, smirk, lean back.
    private static func coolShades() -> EmotionClip {
        var c = EmotionClip(.coolShades, duration: 2.4)
        c.prop(PropEvent(.sunglasses, at: 0.1, life: 2.2, x: 0, y: 9.75, size: 1, space: .body, motion: .dropIn(from: 30)))
        c.prop(PropEvent(.glint, at: 0.8, life: 0.4, x: -20, y: 11.5, size: 3.5, space: .body, motion: .slide(dx: 40, dy: 0)))
        c.mouth(smile: 0.55, width: -0.5, from: 0.5, to: 2.2)
        c.k(.rotation, Key(0, 0), Key(0.6, 0), Key(0.9, -5, .easeOut), Key(1.85, -5), Key(2.25, 0))
        c.k(.armR, Key(0, 0), Key(0.75, 0), Key(1.0, 75, .pop), Key(1.8, 75), Key(2.15, 0))
        c.k(.bodyY, Key(0, 0), Key(0.6, 0), Key(0.75, -1), Key(0.9, 1), Key(1.1, 0))
        return c
    }

    // 10. Big jump, arms up, confetti burst, star eyes.
    private static func celebrate() -> EmotionClip {
        var c = EmotionClip(.celebrate, duration: 2.2)
        c.squash(Key(0, 0), Key(0.18, 0.16, .easeOut), Key(0.32, -0.15, .easeOut), Key(0.6, -0.04), Key(0.78, 0.12, .easeOut),
                 Key(0.95, -0.05), Key(1.15, 0))
        c.k(.bodyY, Key(0, 0), Key(0.18, 0), Key(0.48, 17, .easeOut), Key(0.78, 0, .easeIn), Key(2.2, 0))
        c.k([.armL, .armR], Key(0, 0), Key(0.2, 40), Key(0.4, 160, .pop), Key(1.6, 150), Key(2.05, 0))
        c.osc(.armL, amp: 10, hz: 3, from: 0.9, to: 1.6)
        c.osc(.armR, amp: 10, hz: 3, from: 0.9, to: 1.6, phase: .pi)
        c.k([.leg0, .leg1, .leg2, .leg3], Key(0.3, 0), Key(0.48, 2), Key(0.72, 0))
        c.eye(.star, 0.25, 1.9)
        c.mouth(smile: 1, open: 0.7, from: 0.15, to: 2.0)
        c.hold(.blush, 0.6, from: 0.2, to: 2.0)
        for i in 0..<30 {
            let h1 = hashUnit(i, 1), h2 = hashUnit(i, 2), h3 = hashUnit(i, 3)
            c.prop(PropEvent(.confetti(i % 5), at: 0.42 + h3 * 0.08, life: 1.5, x: (h1 - 0.5) * 20, y: 28,
                             size: 2.2 + h2 * 1.4,
                             motion: .ballistic(vx: (h1 - 0.5) * 95, vy: 42 + h2 * 34, gravity: 75, spin: (h3 - 0.5) * 900),
                             rotation: h2 * 180, seed: i))
        }
        c.prop(PropEvent(.sparkle, at: 0.45, life: 0.6, x: -38, y: 34, size: 6))
        c.prop(PropEvent(.sparkle, at: 0.6, life: 0.6, x: 38, y: 30, size: 7))
        return c
    }

    // 11. Sweat drop, darting eyes, shivers.
    private static func worried() -> EmotionClip {
        var c = EmotionClip(.worried, duration: 2.2)
        c.prop(PropEvent(.sweat, at: 0.2, life: 1.7, x: 25, y: 22, size: 5, space: .body, motion: .slide(dx: 1, dy: -10)))
        c.k(.gazeX, Key(0, 0), Key(0.25, -1.8), Key(0.55, 1.8), Key(0.85, -1.8), Key(1.15, 1.8), Key(1.5, 0))
        c.osc(.bodyX, amp: 0.5, hz: 10, from: 0.2, to: 2.0)
        c.hold(.browOpacity, 1, from: 0.05, to: 2.1)
        c.hold(.browAngle, 18, from: 0.05, to: 2.1)
        c.hold(.browY, 0.5, from: 0.05, to: 2.1)
        c.mouth(smile: -0.4, width: -1, from: 0.05, to: 2.1)
        c.osc(.mouthSmile, amp: 0.25, hz: 4, from: 0.2, to: 1.9)
        c.squash(Key(0, 0), Key(0.3, 0.04), Key(1.8, 0.04), Key(2.15, 0))
        c.hold([.armL, .armR], -10, from: 0.05, to: 2.1)
        return c
    }

    // 12. Sinks like a squishy balloon, waves a tiny white flag. Cute, not sad.
    private static func deflated() -> EmotionClip {
        var c = EmotionClip(.deflated, duration: 2.8)
        c.k(.squashY, Key(0, 0), Key(1.0, -0.3, .easeInOut), Key(2.2, -0.28), Key(2.75, 0, .springy))
        c.k(.squashX, Key(0, 0), Key(1.0, 0.12, .easeInOut), Key(2.2, 0.11), Key(2.75, 0, .springy))
        c.k([.lidL, .lidR], Key(0, 0), Key(0.8, 0.55), Key(2.3, 0.55), Key(2.7, 0))
        c.k(.armR, Key(0, 0), Key(1.0, 0), Key(1.2, 70, .pop), Key(2.2, 70), Key(2.55, 0))
        c.osc(.armR, amp: 12, hz: 2.4, from: 1.3, to: 2.2)
        c.hold(.armL, -8, from: 0.1, to: 2.6, ramp: 0.5)
        c.mouth(smile: -0.15, width: -1.5, from: 0.3, to: 2.5)
        c.prop(PropEvent(.flag, at: 1.15, life: 1.15, x: 42, y: 28, size: 9, motion: .bob(amplitude: 0.8)))
        return c
    }

    // 13. Puffs up red, angry brows, steam, a stomp.
    private static func grumpy() -> EmotionClip {
        var c = EmotionClip(.grumpy, duration: 1.8)
        c.k(.squashX, Key(0, 0), Key(0.3, 0.08, .easeOut), Key(1.4, 0.08), Key(1.75, 0))
        c.k(.squashY, Key(0, 0), Key(0.3, 0.06, .easeOut), Key(1.4, 0.06), Key(1.75, 0))
        c.hold(.tint, 0.75, from: 0.05, to: 1.75, ramp: 0.3)
        c.hold(.browOpacity, 1, from: 0.05, to: 1.7, ramp: 0.15)
        c.hold(.browAngle, -22, from: 0.05, to: 1.7, ramp: 0.15)
        c.hold(.browY, -1, from: 0.05, to: 1.7, ramp: 0.15)
        c.hold([.lidL, .lidR], 0.25, from: 0.05, to: 1.7)
        c.mouth(smile: -0.6, width: -1, from: 0.1, to: 1.7)
        c.k(.leg1, Key(0, 0), Key(0.6, 0), Key(0.72, 4, .easeOut), Key(0.82, 0, .easeIn))
        c.k(.leg2, Key(0, 0), Key(1.0, 0), Key(1.12, 4, .easeOut), Key(1.22, 0, .easeIn))
        c.k(.bodyY, Key(0, 0), Key(0.82, 0), Key(0.86, -0.8), Key(0.95, 0), Key(1.22, 0), Key(1.26, -0.8), Key(1.35, 0))
        c.hold([.armL, .armR], -6, from: 0.05, to: 1.7)
        for (i, t) in [0.4, 0.9].enumerated() {
            c.prop(PropEvent(.puff, at: t, life: 0.6, x: -35, y: 20, size: 6, motion: .slide(dx: -8, dy: 7), seed: i))
            c.prop(PropEvent(.puff, at: t + 0.05, life: 0.6, x: 35, y: 20, size: 6, motion: .slide(dx: 8, dy: 7), seed: i + 2))
        }
        return c
    }

    // 14. A springy wink with a sparkle.
    private static func wink() -> EmotionClip {
        var c = EmotionClip(.wink, duration: 1.0)
        c.k(.lidR, Key(0, 0), Key(0.12, 1, .easeOut), Key(0.55, 1), Key(0.75, 0, .springy))
        c.prop(PropEvent(.sparkle, at: 0.18, life: 0.55, x: 26, y: 15, size: 6))
        c.k(.rotation, Key(0, 0), Key(0.15, -4), Key(0.6, -4), Key(0.95, 0))
        c.k(.bodyY, Key(0, 0), Key(0.15, -1), Key(0.3, 0.6), Key(0.5, 0))
        c.mouth(smile: 0.75, from: 0.03, to: 0.95, ramp: 0.15)
        c.hold(.blush, 0.4, from: 0.05, to: 0.95)
        return c
    }

    // 15. Steps to a 120 bpm beat, notes float out.
    private static func dance() -> EmotionClip {
        var c = EmotionClip(.dance, duration: 2.8)
        let a = 0.1, b = 2.7
        c.osc(.bodyX, amp: 3, hz: 1, from: a, to: b, fade: 0.25)
        c.osc(.rotation, amp: 7, hz: 1, from: a, to: b, fade: 0.25)
        c.osc(.squashY, amp: 0.05, hz: 2, from: a, to: b, phase: .pi / 2, fade: 0.25)
        c.osc(.leg0, amp: 2.5, hz: 1, from: a, to: b)
        c.osc(.leg2, amp: 2.5, hz: 1, from: a, to: b)
        c.osc(.leg1, amp: 2.5, hz: 1, from: a, to: b, phase: .pi)
        c.osc(.leg3, amp: 2.5, hz: 1, from: a, to: b, phase: .pi)
        c.hold([.armL, .armR], 55, from: a, to: b, ramp: 0.3)
        c.osc(.armL, amp: 35, hz: 1, from: a, to: b, fade: 0.3)
        c.osc(.armR, amp: 35, hz: 1, from: a, to: b, phase: .pi, fade: 0.3)
        c.eye(.happy, 0.1, 2.6)
        c.mouth(smile: 0.9, open: 0.3, from: 0.1, to: 2.65)
        c.hold(.blush, 0.4, from: 0.1, to: 2.65)
        for i in 0..<5 {
            let left = i % 2 == 0
            c.prop(PropEvent(i % 3 == 0 ? .note2 : .note, at: 0.2 + Double(i) * 0.5, life: 1.0, x: left ? -28 : 28, y: 24,
                             size: 7, motion: .floatUp(dx: left ? -6 : 6, dy: 16, wobble: 2), seed: i))
        }
        return c
    }

    // 16. Looks down, full blush, shrinks a little.
    private static func shy() -> EmotionClip {
        var c = EmotionClip(.shy, duration: 2.0)
        c.hold(.gazeX, -1.8, from: 0, to: 1.95, ramp: 0.3)
        c.hold(.gazeY, -1.4, from: 0, to: 1.95, ramp: 0.3)
        c.hold(.blush, 1, from: 0, to: 1.95, ramp: 0.35)
        c.hold(.squashX, -0.05, from: 0, to: 1.95, ramp: 0.35)
        c.hold(.squashY, -0.06, from: 0, to: 1.95, ramp: 0.35)
        c.hold([.armL, .armR], -12, from: 0, to: 1.95, ramp: 0.3)
        c.osc(.rotation, amp: 2.5, hz: 0.8, from: 0.2, to: 1.9, fade: 0.3)
        c.mouth(smile: 0.45, width: -2, from: 0.15, to: 1.85)
        c.hold([.lidL, .lidR], 0.25, from: 0, to: 1.95)
        return c
    }

    // 17. Squinty build-up, ACHOO jolt with puffs, sheepish blink.
    private static func sneeze() -> EmotionClip {
        var c = EmotionClip(.sneeze, duration: 1.8)
        c.squash(Key(0, 0), Key(0.35, -0.08), Key(0.5, -0.02), Key(0.85, -0.12, .easeOut), Key(0.95, 0.15, .easeOut),
                 Key(1.15, -0.05), Key(1.4, 0))
        c.k(.bodyX, Key(0, 0), Key(0.9, 0), Key(0.98, -4, .easeOut), Key(1.45, 0, .springy))
        c.k(.rotation, Key(0, 0), Key(0.85, 3), Key(0.97, -6, .easeOut), Key(1.4, 0))
        c.eye(.squeeze, 0.2, 1.05)
        c.k([.lidL, .lidR], Key(0, 0), Key(1.2, 0), Key(1.3, 1), Key(1.42, 0))
        c.k(.mouthOpacity, Key(0, 0), Key(0.2, 1), Key(1.5, 1), Key(1.75, 0))
        c.k(.mouthOpen, Key(0, 0), Key(0.35, 0.4), Key(0.5, 0.2), Key(0.85, 0.6), Key(0.95, 1.0), Key(1.15, 0.15), Key(1.4, 0))
        c.k(.mouthSmile, Key(0, 0), Key(1.15, 0), Key(1.3, 0.4), Key(1.7, 0))
        c.k([.armL, .armR], Key(0, 0), Key(0.85, 10), Key(0.97, 45, .pop), Key(1.4, 0))
        c.hold(.blush, 0.5, from: 1.1, to: 1.78)
        c.prop(PropEvent(.text("ACHOO!"), at: 0.95, life: 0.7, x: 0, y: 38, size: 8))
        for i in 0..<5 {
            let h = hashUnit(i, 7)
            c.prop(PropEvent(.puff, at: 0.95, life: 0.55, x: 4, y: 3, size: 3 + h * 2,
                             motion: .ballistic(vx: 20 + h * 25, vy: 6 + Double(i) * 4 - 8, gravity: 10, spin: 0), seed: i))
        }
        return c
    }

    // 18. Arms pump up into "muscles", smug closed eyes.
    private static func flex() -> EmotionClip {
        var c = EmotionClip(.flex, duration: 2.0)
        c.hold(.squashY, 0.06, from: 0, to: 1.95, ramp: 0.25)
        c.k([.armL, .armR], Key(0, 0), Key(0.3, 100, .pop), Key(1.6, 100), Key(1.95, 0))
        c.k([.armScaleL, .armScaleR], Key(0, 0), Key(0.45, 0), Key(0.6, 0.35, .pop), Key(0.8, 0.22), Key(1.0, 0.38, .pop),
            Key(1.2, 0.22), Key(1.45, 0.35, .pop), Key(1.9, 0))
        c.eye(.closed, 0.2, 1.75)
        c.mouth(smile: 0.7, from: 0.15, to: 1.85)
        c.k(.bodyY, Key(0, 0), Key(0.3, 1.5), Key(1.6, 1.5), Key(1.95, 0))
        c.prop(PropEvent(.sparkle, at: 0.62, life: 0.5, x: -44, y: 28, size: 6))
        c.prop(PropEvent(.sparkle, at: 1.02, life: 0.5, x: 44, y: 28, size: 6))
        c.prop(PropEvent(.sparkle, at: 1.47, life: 0.45, x: -40, y: 34, size: 5))
        return c
    }

    // 19. Cookie rises up, three chomps, crumbs, happy wiggle.
    private static func snack() -> EmotionClip {
        var c = EmotionClip(.snack, duration: 2.6)
        c.prop(PropEvent(.cookie, at: 0.05, life: 1.75, x: 0, y: -22, size: 6.5, motion: .rise(dy: 22)))
        c.hold(.gazeY, -1.3, from: 0.1, to: 1.75, ramp: 0.3)
        c.k(.mouthOpacity, Key(0, 0), Key(0.4, 1), Key(2.3, 1), Key(2.55, 0))
        c.k(.mouthOpen, Key(0, 0), Key(0.5, 0), Key(0.6, 0.8), Key(0.72, 0), Key(1.0, 0.8), Key(1.12, 0),
            Key(1.4, 0.8), Key(1.52, 0), Key(1.75, 0))
        c.k(.mouthSmile, Key(0, 0), Key(1.6, 0.2), Key(1.8, 0.9), Key(2.3, 0.9), Key(2.55, 0))
        c.osc(.squashY, amp: 0.035, hz: 2.5, from: 0.5, to: 1.6, phase: .pi)
        c.hold([.armL, .armR], 45, from: 0.1, to: 1.8, ramp: 0.3)
        c.eye(.happy, 1.75, 2.48)
        c.osc(.rotation, amp: 5, hz: 3, from: 1.75, to: 2.5)
        c.hold(.blush, 0.55, from: 1.6, to: 2.55)
        for (i, t) in [0.62, 1.02, 1.42].enumerated() {
            for j in 0..<3 {
                let h = hashUnit(i * 3 + j, 11)
                c.prop(PropEvent(.crumb, at: t, life: 0.7, x: (h - 0.5) * 6, y: 2, size: 1.4,
                                 motion: .ballistic(vx: (h - 0.5) * 40, vy: 8 + h * 8, gravity: 90, spin: 300), seed: i * 3 + j))
            }
        }
        return c
    }

    // 20. A fake-3D spin, sparkles, landing squash.
    private static func twirl() -> EmotionClip {
        var c = EmotionClip(.twirl, duration: 1.6)
        // A full turn ends at 1 (looks identical to 0), then snaps back to 0 invisibly.
        c.k(.turn, Key(0, 0), Key(0.15, 0), Key(1.05, 1, .easeInOut), Key(1.06, 0, .hold))
        c.squash(Key(0, 0), Key(0.15, 0.1), Key(0.3, -0.05), Key(1.05, -0.05), Key(1.15, 0.1, .easeOut), Key(1.35, -0.03),
                 Key(1.55, 0))
        c.k(.bodyY, Key(0, 0), Key(0.2, 0), Key(0.55, 6, .easeOut), Key(1.0, 0, .easeIn))
        c.k([.armL, .armR], Key(0, 0), Key(0.25, 80), Key(1.0, 80), Key(1.4, 0))
        c.eye(.happy, 1.08, 1.52)
        c.mouth(smile: 0.8, open: 0.25, from: 1.05, to: 1.55, ramp: 0.12)
        for (i, p) in [(0.4, -32.0, 14.0), (0.6, 32.0, 24.0), (0.8, -28.0, 32.0)].enumerated() {
            c.prop(PropEvent(.sparkle, at: p.0, life: 0.5, x: p.1, y: p.2, size: 5, seed: i))
        }
        return c
    }
}
