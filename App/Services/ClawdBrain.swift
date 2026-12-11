import Foundation
import CoreGraphics
import Observation
import ClawdCore

/// Drives the pure `BehaviorEngine` with a real clock: one task sleeps until the next deadline, nothing polls.
@Observable
final class ClawdBrain {
    private(set) var mode: BehaviorMode = .idle

    @ObservationIgnored var onModeChange: ((BehaviorMode, BehaviorMode) -> Void)?
    /// You just sent Claude Code or Codex a message. Called before the mode changes, so the bubble can
    /// greet it instead of showing an ordinary thought first.
    @ObservationIgnored var onRequest: ((ActivitySource) -> Void)?
    @ObservationIgnored private let engine: BehaviorEngine
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var lastSnapshot = ActivitySnapshot()
    @ObservationIgnored private var workStart: Double?

    static var now: Double { Date().timeIntervalSinceReferenceDate }

    /// Seconds since the last keyboard, mouse or trackpad input anywhere on the Mac.
    static var userIdle: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    init(settings: BehaviorSettings) {
        engine = BehaviorEngine(now: Self.now, settings: settings)
    }

    var hasRealActivity: Bool { engine.hasRealActivity }
    var activity: ActivitySnapshot { lastSnapshot }

    func updateSettings(_ settings: BehaviorSettings) {
        engine.settings = settings
        sync()
    }

    func send(_ input: BehaviorInput) {
        engine.handle(input, now: Self.now)
        sync()
    }

    /// Turns tracker snapshots into start / update / end inputs.
    func activityChanged(_ snapshot: ActivitySnapshot) {
        let now = Self.now
        let wasBusy = lastSnapshot.anyBusy
        let oldPrimary = lastSnapshot.primary
        // Messages you sent since the last look, newest last (only while that app is still at it).
        let requests = snapshot.newRequests(since: lastSnapshot)
            .filter { snapshot[$0].busy }
            .sorted { (snapshot[$0].lastPrompt ?? .distantPast) < (snapshot[$1].lastPrompt ?? .distantPast) }
        lastSnapshot = snapshot
        if snapshot.anyBusy, let primary = snapshot.primary {
            if !wasBusy {
                workStart = now
                engine.handle(.activityStarted(primary.source, primary.category), now: now)
            } else if oldPrimary?.source != primary.source || oldPrimary?.category != primary.category {
                engine.handle(.activityUpdated(primary.source, primary.category), now: now)
            }
        } else if wasBusy {
            engine.handle(.activityEnded(workDuration: now - (workStart ?? now)), now: now)
            workStart = nil
        }
        if let source = requests.last {
            engine.handle(.requestSent(source), now: now)
            onRequest?(source)
        }
        sync()
    }

    /// Call after the Mac wakes: catches up on everything that came due while it slept.
    func catchUp() {
        engine.tick(now: Self.now, userIdle: Self.userIdle)
        sync()
    }

    private func sync() {
        let m = engine.mode
        if m != mode {
            let old = mode
            mode = m
            onModeChange?(old, m)
        }
        reschedule()
    }

    private func reschedule() {
        timer?.cancel()
        let now = Self.now
        let delay = max(0.01, engine.nextDeadline(now: now, userIdle: Self.userIdle) - now)
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.engine.tick(now: Self.now, userIdle: Self.userIdle)
            self.sync()
        }
    }

    func stop() { timer?.cancel() }
}
