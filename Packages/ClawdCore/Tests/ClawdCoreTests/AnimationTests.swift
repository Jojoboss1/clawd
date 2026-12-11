import Foundation
import Testing
@testable import ClawdCore

@Suite("Easing & keyframes")
struct EasingTests {
    @Test(arguments: [Easing.linear, .easeIn, .easeOut, .easeInOut, .sineInOut, .backOut(1.7), .springy, .bouncy, .hold])
    func endpointsAreExact(_ e: Easing) {
        #expect(e.apply(0) == 0)
        #expect(e.apply(1) == 1)
        #expect(e.apply(-1) == 0)
        #expect(e.apply(2) == 1)
    }

    @Test func monotonicEasesAreMonotonic() {
        for e in [Easing.linear, .easeIn, .easeOut, .easeInOut, .sineInOut] {
            var last = -1.0
            for i in 0...100 {
                let v = e.apply(Double(i) / 100)
                #expect(v >= last - 1e-12)
                last = v
            }
        }
    }

    @Test func trackInterpolates() {
        let t = Track(.bodyY, [Key(0, 0), Key(1, 10, .linear), Key(2, 0, .linear)])
        #expect(t.value(at: -1) == 0)
        #expect(abs(t.value(at: 0.5) - 5) < 1e-9)
        #expect(t.value(at: 1) == 10)
        #expect(abs(t.value(at: 1.5) - 5) < 1e-9)
        #expect(t.value(at: 3) == 0)
    }

    @Test func oscillatorFadesToZero() {
        let o = Oscillator(.bodyX, amplitude: 3, hz: 2, from: 0.5, to: 1.5)
        #expect(o.value(at: 0.5) == 0)
        #expect(o.value(at: 1.5) == 0)
        #expect(o.value(at: 2) == 0)
    }
}

@Suite("Emotion catalog")
struct EmotionCatalogTests {
    @Test func thereAreExactlyTwentyEmotions() {
        #expect(Emotion.allCases.count == 20)
        #expect(Set(Emotion.allCases.map(\.rawValue)).count == 20)
    }

    @Test(arguments: Emotion.allCases)
    func clipStartsAndEndsNeutral(_ e: Emotion) {
        let clip = EmotionCatalog.clip(for: e)
        #expect(clip.duration > 0.5 && clip.duration <= 3.0)
        #expect(clip.pose(at: 0).isApproximatelyNeutral(tolerance: 1e-6), "\(e) not neutral at start")
        #expect(clip.pose(at: clip.duration).isApproximatelyNeutral(tolerance: 1e-6), "\(e) not neutral at end")
        #expect(clip.eyes(at: 0).amount == 0)
        #expect(clip.eyes(at: clip.duration).amount == 0)
    }

    @Test(arguments: Emotion.allCases)
    func clipValuesStayFiniteAndSane(_ e: Emotion) {
        let clip = EmotionCatalog.clip(for: e)
        for i in 0...200 {
            let t = clip.duration * Double(i) / 200
            let pose = clip.pose(at: t)
            #expect(pose.isFinite)
            #expect(abs(pose[.bodyY]) <= 20, "\(e) jumps out of the stage")
            #expect(abs(pose[.rotation]) <= 20)
            for prop in clip.props(at: t) {
                #expect(prop.x.isFinite && prop.y.isFinite && prop.alpha >= 0 && prop.alpha <= 1)
            }
        }
    }

    @Test func everyEmotionDoesSomethingVisible() {
        for e in Emotion.allCases {
            let clip = EmotionCatalog.clip(for: e)
            let moving = (0...40).contains { i in
                let t = clip.duration * Double(i) / 40
                return !clip.pose(at: t).isApproximatelyNeutral(tolerance: 0.01) || clip.eyes(at: t).amount > 0
            }
            #expect(moving, "\(e) is static")
        }
    }
}
