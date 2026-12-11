import Foundation

public enum ActivitySource: String, Sendable, Codable, CaseIterable {
    case claude, codex
}

public enum ActivityCategory: String, Sendable, Codable, CaseIterable {
    case thinking, reading, editing, running, searching, subagents
}

public enum ThoughtKind: Sendable, Equatable {
    case activity(ActivitySource, ActivityCategory)
    case musing
}

/// Clawd is always in exactly one of these. The thought bubble is visible only in `.thinking`
/// and an emotion clip plays only in `.emoting`, so the two can never be on screen together.
public enum BehaviorMode: Sendable, Equatable {
    case idle
    case emoting(Emotion, startedAt: Double)
    case thinking(ThoughtKind, startedAt: Double)
    case sleeping(since: Double)
    case dragging

    public var isThinking: Bool { if case .thinking = self { true } else { false } }
    public var isEmoting: Bool { if case .emoting = self { true } else { false } }
    public var isSleeping: Bool { if case .sleeping = self { true } else { false } }
    public var emotion: Emotion? { if case let .emoting(e, _) = self { e } else { nil } }
    public var thought: ThoughtKind? { if case let .thinking(k, _) = self { k } else { nil } }
}

public enum EmotionFrequency: String, Sendable, Codable, CaseIterable {
    case off, rare, normal, lively

    public var interval: ClosedRange<Double>? {
        switch self {
        case .off: nil
        case .rare: 180...360
        case .normal: 60...150
        case .lively: 30...60
        }
    }

    public var displayName: String { rawValue.capitalized }
}

public struct BehaviorSettings: Sendable, Equatable {
    public var emotionFrequency: EmotionFrequency
    public var musingsEnabled: Bool
    /// Seconds of no user input before Clawd yawns and falls asleep; nil = never.
    public var sleepAfter: Double?

    public init(emotionFrequency: EmotionFrequency = .normal, musingsEnabled: Bool = true, sleepAfter: Double? = 600) {
        self.emotionFrequency = emotionFrequency
        self.musingsEnabled = musingsEnabled
        self.sleepAfter = sleepAfter
    }
}

public enum BehaviorInput: Sendable, Equatable {
    case click
    case doubleClick
    case longHover
    case dragBegan
    case dragEnded(speed: Double)
    case activityStarted(ActivitySource, ActivityCategory)
    case activityUpdated(ActivitySource, ActivityCategory)
    case activityEnded(workDuration: Double)
    /// You just sent Claude Code or Codex a message: think right away, cutting any face short.
    case requestSent(ActivitySource)
    /// Usage reactions (worried, deflated, celebrate, grumpy). Waits while real work is happening.
    case alert(Emotion)
    /// Explicit request from the menu: plays even during thinking (bubble pops first).
    case play(Emotion)
    case forceMusing
    case forceSleep
}

/// Deterministic state machine for what Clawd is doing. Time is seconds on any monotonic clock.
/// No timers inside: the app calls `tick` at `nextDeadline`.
public final class BehaviorEngine {
    public static let emotionToThinkingGap = 0.22
    public static let thinkingToEmotionGap = 0.26
    static let alertTTL = 600.0
    static let perEmotionCooldown = 180.0
    static let celebrateWorkMinimum = 45.0
    static let celebrateCooldown = 300.0

    public private(set) var mode: BehaviorMode = .idle
    public var settings: BehaviorSettings {
        didSet { if settings != oldValue { scheduleRandom(from: lastNow) } }
    }

    private var rng: SeededRNG
    private var activity: ThoughtKind?
    private var pendingThinkingAt: Double?
    private var pendingEmotion: (emotion: Emotion, at: Double)?
    private var queuedAlerts: [(emotion: Emotion, at: Double)] = []
    private var musingEndsAt: Double?
    private var nextRandomEmotionAt: Double?
    private var nextMusingAt: Double?
    private var lastEmotionEnd = -Double.infinity
    private var lastThinkingEnd = -Double.infinity
    private var lastActivityEnd: Double
    private var lastPlayed: [Emotion: Double] = [:]
    private var bag: [Emotion] = []
    private var sleepAfterYawn = false
    private var lastCelebration = -Double.infinity
    private var lastHoverReaction = -Double.infinity
    private var lastNow: Double

    public init(now: Double, settings: BehaviorSettings = .init(), seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        self.settings = settings
        self.rng = SeededRNG(seed: seed)
        self.lastActivityEnd = now
        self.lastNow = now
        scheduleRandom(from: now)
    }

    public var hasRealActivity: Bool { activity != nil }

    // MARK: - Inputs

    public func handle(_ input: BehaviorInput, now: Double) {
        lastNow = now
        switch input {
        case .click:
            reactToTouch(Emotion.clickReactions.randomElement(using: &rng)!, now: now)

        case .doubleClick:
            let e = Emotion.allCases.filter { $0 != .yawn && $0 != .deflated }.randomElement(using: &rng)!
            if case let .emoting(current, start) = mode, now - start < 0.7, Emotion.clickReactions.contains(current) {
                emote(e, now: now)
            } else {
                reactToTouch(e, now: now)
            }

        case .longHover:
            guard mode == .idle, now - lastHoverReaction > 120 else { return }
            lastHoverReaction = now
            startEmotion([Emotion.shy, .loveStruck].randomElement(using: &rng)!, now: now)

        case .dragBegan:
            pendingThinkingAt = nil
            pendingEmotion = nil
            musingEndsAt = nil
            sleepAfterYawn = false
            setMode(.dragging, now: now)

        case let .dragEnded(speed):
            setMode(.idle, now: now)
            if let activity {
                startThinking(activity, now: now)
            } else {
                startEmotion(speed > 1500 ? .dizzy : .surprised, now: now)
            }

        case let .activityStarted(source, category):
            activity = .activity(source, category)
            applyActivity(now: now)

        case let .activityUpdated(source, category):
            activity = .activity(source, category)
            if case let .thinking(.activity, start) = mode {
                mode = .thinking(.activity(source, category), startedAt: start)
            } else {
                applyActivity(now: now)
            }

        case let .activityEnded(workDuration):
            activity = nil
            lastActivityEnd = now
            pendingThinkingAt = nil
            if case .thinking(.activity, _) = mode {
                setMode(.idle, now: now)
                if workDuration >= Self.celebrateWorkMinimum, now - lastCelebration >= Self.celebrateCooldown {
                    lastCelebration = now
                    let e: Emotion = rng.next() % 3 == 0 ? .flex : .celebrate
                    pendingEmotion = (e, now + Self.thinkingToEmotionGap)
                }
            }

        case let .requestSent(source):
            activity = .activity(source, .thinking)
            pendingEmotion = nil
            if case .emoting = mode {
                // Unlike other work, a message you just sent doesn't wait for the face to finish.
                sleepAfterYawn = false
                setMode(.idle, now: now)
                pendingThinkingAt = now + Self.emotionToThinkingGap
            } else {
                applyActivity(now: now)
            }

        case let .alert(e):
            let busy = activity != nil || mode.isEmoting || mode == .dragging || pendingEmotion != nil
            if busy || {
                if case .thinking(.activity, _) = mode { return true } else { return false }
            }() {
                if !queuedAlerts.contains(where: { $0.emotion == e }) { queuedAlerts.append((e, now)) }
            } else {
                reactToTouch(e, now: now, force: true)
            }

        case let .play(e):
            switch mode {
            case .dragging:
                return
            case .thinking:
                setMode(.idle, now: now)
                musingEndsAt = nil
                pendingEmotion = (e, now + Self.thinkingToEmotionGap)
            case .idle, .sleeping, .emoting:
                pendingEmotion = nil
                emote(e, now: now)
            }

        case .forceMusing:
            if mode == .idle { startMusing(now: now) }

        case .forceSleep:
            switch mode {
            case .idle, .emoting:
                sleepAfterYawn = true
                pendingEmotion = nil
                emote(.yawn, now: now)
            default:
                break
            }
        }
    }

    // MARK: - Time

    /// Advance timers. `userIdle` = seconds since the last keyboard/mouse input anywhere on the Mac.
    public func tick(now: Double, userIdle: Double) {
        lastNow = now

        // An emotion finished.
        if case let .emoting(e, start) = mode, now >= start + e.duration {
            setMode(.idle, now: now)
            if e == .yawn, sleepAfterYawn {
                sleepAfterYawn = false
                mode = .sleeping(since: now)
            }
        }

        // Thinking that waited for an emotion to blend out.
        if let at = pendingThinkingAt, now >= at {
            pendingThinkingAt = nil
            if mode == .idle, let activity { startThinking(activity, now: now) }
        }

        // Real activity has priority over everything idle.
        if mode == .idle, let activity, pendingThinkingAt == nil {
            startThinking(activity, now: now)
        }

        // A musing ran its course.
        if case .thinking(.musing, _) = mode, let end = musingEndsAt, now >= end {
            musingEndsAt = nil
            setMode(.idle, now: now)
        }

        // Something waited for the bubble to pop.
        if let pending = pendingEmotion, now >= pending.at, mode == .idle {
            pendingEmotion = nil
            startEmotion(pending.emotion, now: now, force: true)
        }

        // Usage alerts that waited for quiet.
        queuedAlerts.removeAll { now - $0.at > Self.alertTTL }
        if mode == .idle, activity == nil, pendingEmotion == nil, !queuedAlerts.isEmpty {
            let alert = queuedAlerts.removeFirst()
            startEmotion(alert.emotion, now: now, force: true)
        }

        // Falling asleep / waking up.
        if mode == .idle, activity == nil, pendingEmotion == nil, let sleepAfter = settings.sleepAfter, userIdle >= sleepAfter {
            sleepAfterYawn = true
            startEmotion(.yawn, now: now, force: true)
        }
        if case .sleeping = mode, userIdle < 3 {
            setMode(.idle, now: now)
            startEmotion(.wave, now: now, force: true)
        }

        // A random emotion.
        if mode == .idle, activity == nil, pendingEmotion == nil, let next = nextRandomEmotionAt, now >= next {
            if now - lastActivityEnd >= 20, now - lastEmotionEnd >= 30, now - lastThinkingEnd >= 5,
               let e = drawFromBag(now: now) {
                startEmotion(e, now: now, force: true)
                scheduleNextRandomEmotion(from: now)
                nextMusingAt = nextMusingAt.map { max($0, now + 30) }
            } else {
                nextRandomEmotionAt = now + 10
            }
        }

        // A random musing.
        if mode == .idle, activity == nil, pendingEmotion == nil, settings.musingsEnabled, let next = nextMusingAt, now >= next {
            if now - lastActivityEnd >= 60, now - lastEmotionEnd >= 8 {
                startMusing(now: now)
                nextMusingAt = now + Double.random(in: 120...300, using: &rng)
                nextRandomEmotionAt = nextRandomEmotionAt.map { max($0, now + 30) }
            } else {
                nextMusingAt = now + 15
            }
        }
    }

    /// When the app should call `tick` next.
    public func nextDeadline(now: Double, userIdle: Double) -> Double {
        var deadlines: [Double] = []
        if case let .emoting(e, start) = mode { deadlines.append(start + e.duration) }
        if let t = pendingThinkingAt { deadlines.append(t) }
        if let p = pendingEmotion { deadlines.append(p.at) }
        if case .thinking(.musing, _) = mode, let end = musingEndsAt { deadlines.append(end) }
        if mode == .idle, activity == nil {
            if let n = nextRandomEmotionAt { deadlines.append(n) }
            if settings.musingsEnabled, let n = nextMusingAt { deadlines.append(n) }
            if let s = settings.sleepAfter { deadlines.append(now + max(1, s - userIdle)) }
        }
        if case .sleeping = mode { deadlines.append(now + 2) }
        return max(now + 0.02, deadlines.min() ?? now + 60)
    }

    // MARK: - Helpers

    private func setMode(_ newMode: BehaviorMode, now: Double) {
        switch mode {
        case .emoting: lastEmotionEnd = now
        case .thinking: lastThinkingEnd = now
        default: break
        }
        mode = newMode
    }

    /// A click / double-click / alert: plays from idle, wakes from sleep, pops a musing first.
    private func reactToTouch(_ e: Emotion, now: Double, force: Bool = false) {
        switch mode {
        case .idle:
            startEmotion(e, now: now, force: true)
        case .sleeping:
            setMode(.idle, now: now)
            startEmotion(force ? e : .wave, now: now, force: true)
        case .thinking(.musing, _):
            musingEndsAt = nil
            setMode(.idle, now: now)
            pendingEmotion = (e, now + Self.thinkingToEmotionGap)
        default:
            break
        }
    }

    private func startEmotion(_ e: Emotion, now: Double, force: Bool = false) {
        guard mode == .idle || mode.isSleeping else { return }
        if !force, let last = lastPlayed[e], now - last < Self.perEmotionCooldown { return }
        let earliest = lastThinkingEnd + Self.thinkingToEmotionGap
        if now < earliest {
            pendingEmotion = (e, earliest)
            return
        }
        setMode(.emoting(e, startedAt: now), now: now)
        lastPlayed[e] = now
    }

    /// Switch straight to an emotion (also from another emotion), still honouring the bubble-pop gap.
    private func emote(_ e: Emotion, now: Double) {
        let earliest = lastThinkingEnd + Self.thinkingToEmotionGap
        if now < earliest {
            if mode.isEmoting { setMode(.idle, now: now) }
            pendingEmotion = (e, earliest)
            return
        }
        setMode(.emoting(e, startedAt: now), now: now)
        lastPlayed[e] = now
    }

    private func startThinking(_ kind: ThoughtKind, now: Double) {
        let earliest = lastEmotionEnd + Self.emotionToThinkingGap
        if now < earliest {
            pendingThinkingAt = earliest
            return
        }
        setMode(.thinking(kind, startedAt: now), now: now)
    }

    private func startMusing(now: Double) {
        musingEndsAt = now + Double.random(in: 6...8.5, using: &rng)
        startThinking(.musing, now: now)
        if !mode.isThinking { musingEndsAt = nil }
    }

    private func applyActivity(now: Double) {
        guard let activity else { return }
        switch mode {
        case .idle:
            pendingEmotion = nil
            startThinking(activity, now: now)
        case .sleeping:
            setMode(.idle, now: now)
            startThinking(activity, now: now)
        case let .thinking(.musing, start):
            musingEndsAt = nil
            mode = .thinking(activity, startedAt: start)
        case let .thinking(.activity, start):
            mode = .thinking(activity, startedAt: start)
        case let .emoting(e, start):
            let remaining = start + e.duration - now
            if remaining >= 1.2 {
                sleepAfterYawn = false
                setMode(.idle, now: now)
                pendingThinkingAt = now + Self.emotionToThinkingGap
            }
        case .dragging:
            break
        }
    }

    private func drawFromBag(now: Double) -> Emotion? {
        for _ in 0..<Emotion.randomPool.count * 2 {
            if bag.isEmpty { bag = Emotion.randomPool.shuffled(using: &rng) }
            let e = bag.removeLast()
            if let last = lastPlayed[e], now - last < Self.perEmotionCooldown { continue }
            return e
        }
        return nil
    }

    private func scheduleRandom(from now: Double) {
        scheduleNextRandomEmotion(from: now)
        nextMusingAt = now + Double.random(in: 90...180, using: &rng)
    }

    private func scheduleNextRandomEmotion(from now: Double) {
        if let range = settings.emotionFrequency.interval {
            nextRandomEmotionAt = now + Double.random(in: range, using: &rng)
        } else {
            nextRandomEmotionAt = nil
        }
    }
}
