import Foundation
import Testing
@testable import ClawdCore

/// Records every mode change so we can check the visual invariants over time.
final class Recorder {
    var log: [(t: Double, mode: BehaviorMode)] = []
    let engine: BehaviorEngine
    var now: Double
    var userIdle: Double = 0

    init(seed: UInt64, settings: BehaviorSettings = .init()) {
        now = 1000
        engine = BehaviorEngine(now: now, settings: settings, seed: seed)
        log.append((now, engine.mode))
    }

    func record() {
        if log.last?.mode != engine.mode { log.append((now, engine.mode)) }
    }

    func send(_ input: BehaviorInput) {
        engine.handle(input, now: now)
        record()
    }

    /// Advance time, ticking at every deadline on the way.
    func advance(_ seconds: Double) {
        let target = now + seconds
        while true {
            let next = engine.nextDeadline(now: now, userIdle: userIdle)
            if next > target { break }
            userIdle += next - now
            now = next
            engine.tick(now: now, userIdle: userIdle)
            record()
        }
        userIdle += target - now
        now = target
        engine.tick(now: now, userIdle: userIdle)
        record()
    }
}

@Suite("Behavior engine")
struct BehaviorTests {
    @Test func clickFromIdlePlaysAReaction() {
        let r = Recorder(seed: 1)
        r.send(.click)
        #expect(Emotion.clickReactions.contains(r.engine.mode.emotion ?? .yawn))
    }

    @Test func activityTurnsIntoThinkingAndEndsWithCelebration() {
        let r = Recorder(seed: 2)
        r.send(.activityStarted(.claude, .reading))
        #expect(r.engine.mode.thought == .activity(.claude, .reading))
        r.advance(60)
        r.send(.activityEnded(workDuration: 60))
        #expect(r.engine.mode == .idle)
        r.advance(0.3)
        #expect(r.engine.mode.emotion == .celebrate || r.engine.mode.emotion == .flex)
    }

    @Test func clickDuringRealWorkDoesNotEmote() {
        let r = Recorder(seed: 3)
        r.send(.activityStarted(.codex, .running))
        r.send(.click)
        #expect(r.engine.mode.isThinking)
    }

    @Test func alertsWaitForWorkToFinishAndExpire() {
        let r = Recorder(seed: 4, settings: .init(emotionFrequency: .off, musingsEnabled: false, sleepAfter: nil))
        r.send(.activityStarted(.claude, .editing))
        r.send(.alert(.worried))
        #expect(r.engine.mode.isThinking)
        r.advance(5)
        r.send(.activityEnded(workDuration: 5))
        r.advance(0.5)
        #expect(r.engine.mode.emotion == .worried)

        // An alert older than 10 minutes is dropped.
        let r2 = Recorder(seed: 5, settings: .init(emotionFrequency: .off, musingsEnabled: false, sleepAfter: nil))
        r2.send(.activityStarted(.claude, .editing))
        r2.send(.alert(.deflated))
        r2.advance(700)
        r2.send(.activityEnded(workDuration: 10))
        r2.advance(1)
        #expect(r2.engine.mode.emotion != .deflated)
    }

    @Test func longEmotionIsInterruptedByWorkShortOneFinishes() {
        let r = Recorder(seed: 6, settings: .init(emotionFrequency: .off, musingsEnabled: false, sleepAfter: nil))
        r.send(.play(.dance)) // 2.8 s
        r.advance(0.3)
        r.send(.activityStarted(.claude, .thinking))
        #expect(r.engine.mode == .idle) // blending out
        r.advance(0.3)
        #expect(r.engine.mode.isThinking)

        let r2 = Recorder(seed: 7, settings: .init(emotionFrequency: .off, musingsEnabled: false, sleepAfter: nil))
        r2.send(.play(.wink)) // 1.0 s, < 1.2 s left → finishes
        r2.send(.activityStarted(.claude, .thinking))
        #expect(r2.engine.mode.emotion == .wink)
        r2.advance(1.3)
        #expect(r2.engine.mode.isThinking)
    }

    @Test func aMessageYouSendStartsThinkingRightAway() {
        let quiet = BehaviorSettings(emotionFrequency: .off, musingsEnabled: false, sleepAfter: nil)
        // Even a face with little time left is cut short; it blends out before the bubble comes.
        let r = Recorder(seed: 10, settings: quiet)
        r.send(.play(.wink)) // 1.0 s
        r.send(.requestSent(.claude))
        #expect(r.engine.mode == .idle)
        r.advance(BehaviorEngine.emotionToThinkingGap + 0.01)
        #expect(r.engine.mode.thought == .activity(.claude, .thinking))

        // It wakes him up.
        let s = Recorder(seed: 11, settings: .init(emotionFrequency: .off, musingsEnabled: false, sleepAfter: 60))
        s.advance(66)
        #expect(s.engine.mode.isSleeping)
        s.send(.requestSent(.codex))
        #expect(s.engine.mode.thought == .activity(.codex, .thinking))

        // A reply just ended and he was about to celebrate: a new message wins.
        let m = Recorder(seed: 12, settings: quiet)
        m.send(.activityStarted(.claude, .editing))
        m.advance(60)
        m.send(.activityEnded(workDuration: 60))
        m.send(.requestSent(.claude))
        m.advance(2)
        #expect(m.engine.mode.thought == .activity(.claude, .thinking))
        #expect(!m.log.contains { $0.mode.isEmoting })

        // Mid-thought about something else, the thought switches to the new message.
        let t = Recorder(seed: 13, settings: quiet)
        t.send(.activityStarted(.claude, .running))
        t.send(.requestSent(.codex))
        #expect(t.engine.mode.thought == .activity(.codex, .thinking))
    }

    @Test func fallsAsleepAndWakesUp() {
        let r = Recorder(seed: 8, settings: .init(emotionFrequency: .off, musingsEnabled: false, sleepAfter: 60))
        r.advance(61)
        #expect(r.engine.mode.emotion == .yawn)
        r.advance(3)
        #expect(r.engine.mode.isSleeping)
        r.userIdle = 0
        r.advance(1)
        #expect(r.engine.mode.emotion == .wave)
    }

    @Test func musingsAndRandomEmotionsHappenWhenQuiet() {
        let r = Recorder(seed: 9, settings: .init(emotionFrequency: .lively, musingsEnabled: true, sleepAfter: nil))
        r.advance(900)
        let emotions = r.log.filter { $0.mode.isEmoting }.count
        let musings = r.log.filter { $0.mode.thought == .musing }.count
        #expect(emotions >= 5)
        #expect(musings >= 2)
    }

    /// The core promise: a thought bubble and an emotion are never on screen together.
    /// Entering thinking always waits for an emotion to blend out, and vice versa.
    @Test func bubbleAndEmotionNeverOverlap() {
        let inputs: [BehaviorInput] = [
            .click, .doubleClick, .longHover, .dragBegan, .dragEnded(speed: 2000), .dragEnded(speed: 100),
            .activityStarted(.claude, .reading), .activityUpdated(.claude, .editing), .activityStarted(.codex, .running),
            .activityEnded(workDuration: 120), .activityEnded(workDuration: 5), .alert(.worried), .alert(.celebrate),
            .play(.dance), .play(.twirl), .forceMusing, .forceSleep, .requestSent(.claude), .requestSent(.codex),
        ]
        for seed in UInt64(0)..<400 {
            var rng = SeededRNG(seed: seed)
            let r = Recorder(seed: seed, settings: .init(emotionFrequency: .lively, musingsEnabled: true, sleepAfter: 300))
            var dragging = false
            for _ in 0..<25 {
                var input = inputs.randomElement(using: &rng)!
                if case .dragEnded = input, !dragging { input = .click }
                if case .dragBegan = input { dragging = true }
                if case .dragEnded = input { dragging = false }
                r.send(input)
                r.advance(Double.random(in: 0.01...4, using: &rng))
                if Bool.random(using: &rng) { r.userIdle = 0 }
            }
            if dragging { r.send(.dragEnded(speed: 0)) }
            r.advance(30)

            var lastEmotionEnd = -Double.infinity, lastThinkingEnd = -Double.infinity
            var previous = BehaviorMode.idle
            for entry in r.log {
                if previous.isEmoting && !entry.mode.isEmoting { lastEmotionEnd = entry.t }
                if previous.isThinking && !entry.mode.isThinking { lastThinkingEnd = entry.t }
                if entry.mode.isThinking && !previous.isThinking && previous != .dragging {
                    #expect(entry.t - lastEmotionEnd >= BehaviorEngine.emotionToThinkingGap - 1e-9,
                            "seed \(seed): thinking started \(entry.t - lastEmotionEnd)s after an emotion")
                }
                if entry.mode.isEmoting && !previous.isEmoting {
                    #expect(entry.t - lastThinkingEnd >= BehaviorEngine.thinkingToEmotionGap - 1e-9,
                            "seed \(seed): emotion started \(entry.t - lastThinkingEnd)s after a thought")
                }
                previous = entry.mode
            }
        }
    }
}

@Suite("Phrases")
struct PhraseTests {
    @Test func bundledPhrasesLoadAndDontRepeatImmediately() {
        let bank = PhraseBank(seed: 1)
        #expect(bank.categories.count >= 10)
        let total = bank.categories.reduce(0) { $0 + bank.phrases(for: $1).count }
        #expect(total >= 140)
        var last: [String] = []
        for _ in 0..<30 {
            let p = bank.phrase(for: .activity(.claude, .reading))
            #expect(!last.suffix(5).contains(p))
            last.append(p)
        }
        #expect(!bank.phrase(for: .musing).isEmpty)
        #expect(!bank.phrase(for: .activity(.codex, .editing)).isEmpty)
        #expect(bank.phrases(for: "claude.request").contains(bank.requestPhrase(for: .claude)))
        #expect(bank.phrases(for: "codex.request").contains(bank.requestPhrase(for: .codex)))
    }
}
