import AppKit
import ClawdCore

/// Shows the thought cloud in its own click-through panel next to Clawd's head, types phrases out and rotates them.
final class ThoughtBubbleController {
    private let panel: NSPanel
    private let view = BubbleView(frame: NSRect(x: 0, y: 0, width: 240, height: 160))
    private var stage: BubbleStage { view.stage }
    private var visible = false
    private var poofing = false
    private var text = ""
    private let clawd: ClawdPanelController
    private let director: AnimationDirector
    private let settings: AppSettings
    private let phrases: PhraseBank
    var usageHigh: () -> Bool = { false }

    private var kind: ThoughtKind?
    /// A message you just sent, to greet when the bubble shows (it may wait for a face to finish).
    private var request: (source: ActivitySource, at: Double)?
    private var phraseShownAt = 0.0
    private var typeTask: Task<Void, Never>?
    private var rotateTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?

    init(clawd: ClawdPanelController, director: AnimationDirector, settings: AppSettings, phrases: PhraseBank) {
        self.clawd = clawd
        self.director = director
        self.settings = settings
        self.phrases = phrases
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.contentView = view
    }

    var isShowing: Bool { visible && !poofing }

    // MARK: - Show / hide

    func show(_ kind: ThoughtKind) {
        let wasShowing = isShowing
        self.kind = kind
        hideTask?.cancel()
        if wasShowing { return }
        let phrase: String
        if let request, AnimationDirector.now - request.at < 3 {
            phrase = phrases.requestPhrase(for: request.source)
        } else {
            phrase = phrases.phrase(for: kind, usageHigh: usageHigh())
        }
        request = nil
        poofing = false
        visible = true
        stage.setHidden()
        present(phrase, animated: false)
        if clawd.panel.childWindows?.contains(panel) != true { clawd.panel.addChildWindow(panel, ordered: .above) }
        panel.orderFrontRegardless()
        stage.animateIn(reduceMotion: reduceMotion)
        scheduleRotation()
    }

    /// You just sent Claude Code or Codex a message: say "got it" now, or as soon as the bubble shows.
    func noteRequest(_ source: ActivitySource) {
        request = (source, AnimationDirector.now)
        guard isShowing else { return }
        request = nil
        present(phrases.requestPhrase(for: source), animated: true)
        scheduleRotation()
    }

    /// The activity changed category (e.g. reading → editing): switch phrase soon, without flicker.
    func update(_ kind: ThoughtKind) {
        guard self.kind != kind else { return }
        self.kind = kind
        if AnimationDirector.now - phraseShownAt > 1.6 { rotate() }
    }

    func hide() {
        kind = nil
        typeTask?.cancel()
        rotateTask?.cancel()
        guard visible else { return }
        poofing = true
        view.setSpokenPhrase(nil)
        stage.poof(reduceMotion: reduceMotion)
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.24))
            guard !Task.isCancelled, let self else { return }
            self.visible = false
            self.poofing = false
            self.stage.setHidden()
            self.clawd.panel.removeChildWindow(self.panel)
            self.panel.orderOut(nil)
        }
    }

    /// Re-anchor after Clawd moved or resized.
    func reposition() {
        guard visible else { return }
        layout(for: text)
    }

    // MARK: - Phrases

    private func scheduleRotation() {
        rotateTask?.cancel()
        let delay = Double.random(in: 4.2...7.0)
        rotateTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.rotate()
        }
    }

    private func rotate() {
        guard let kind, isShowing else { return }
        let phrase = phrases.phrase(for: kind, usageHigh: usageHigh())
        present(phrase, animated: true)
        scheduleRotation()
    }

    private func present(_ phrase: String, animated: Bool) {
        phraseShownAt = AnimationDirector.now
        typeTask?.cancel()
        text = phrase
        layout(for: phrase)
        view.setSpokenPhrase(phrase)
        if reduceMotion { stage.setText(phrase, revealed: phrase.count, fade: animated); return }
        stage.setText(phrase, revealed: 0, fade: animated)
        let total = phrase.count
        typeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(animated ? 0.05 : 0.38))
            // Two characters per step: the same typing speed (about 36 a second) with half the redraws.
            var n = 0
            while n < total {
                guard !Task.isCancelled, let self else { return }
                n = min(total, n + 2)
                self.stage.setRevealed(n)
                try? await Task.sleep(for: .seconds(0.056))
            }
        }
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Layout

    private var k: CGFloat {
        switch settings.size {
        case .small: 0.88
        case .medium: 1
        case .large: 1.14
        case .extraLarge: 1.3
        }
    }

    /// Picks a spot: above-right of his head, else above-left, else beside him when there is no room above.
    private func layout(for phrase: String) {
        let fontSize = 12.5 * k
        let pad = CGSize(width: 17 * k, height: 12 * k)
        let rounded = BubbleTextLayer.font(size: fontSize)
        let maxText = 168 * k
        let bounds = (phrase as NSString).boundingRect(with: NSSize(width: maxText, height: 400),
                                                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                        attributes: [.font: rounded])
        let cloudSize = CGSize(width: ceil(min(maxText, bounds.width)) + pad.width * 2 + 18 * k,
                               height: ceil(bounds.height) + pad.height * 2 + 14 * k)

        let head = clawd.headTopScreenPoint
        let body = clawd.bodyRectOnScreen
        let screen = (NSScreen.screens.first { $0.frame.contains(head) } ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var cloud = CGRect(origin: CGPoint(x: head.x + 2 * k, y: head.y + 24 * k), size: cloudSize)
        if cloud.maxX > screen.maxX - 4 { cloud.origin.x = head.x - 2 * k - cloudSize.width }
        if cloud.maxY > screen.maxY - 4 {
            cloud.origin.y = body.midY - cloudSize.height / 2 + 6 * k
            cloud.origin.x = body.maxX + 16 * k
            if cloud.maxX > screen.maxX - 4 { cloud.origin.x = body.minX - 16 * k - cloudSize.width }
        }
        cloud.origin.x = min(max(cloud.origin.x, screen.minX + 4), screen.maxX - 4 - cloudSize.width)
        cloud.origin.y = min(cloud.origin.y, screen.maxY - 4 - cloudSize.height)

        let side: Double = cloud.midX >= head.x ? 1 : -1
        director.bubbleSide = side
        let tailTarget = CGPoint(x: head.x + side * 9 * k, y: head.y + 4 * k)

        var frame = cloud.union(CGRect(x: tailTarget.x - 6, y: tailTarget.y - 6, width: 12, height: 12)).insetBy(dx: -14, dy: -14)
        frame = frame.integral
        panel.setFrame(frame, display: false)

        // Into the panel's own coordinates, y down.
        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y) }
        stage.apply(BubbleStage.Geometry(panelSize: frame.size,
                                         cloudRect: CGRect(origin: local(CGPoint(x: cloud.minX, y: cloud.maxY)), size: cloudSize),
                                         tail: local(tailTarget), fontSize: fontSize, padding: pad))
    }
}
