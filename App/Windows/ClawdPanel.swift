import AppKit

/// Borderless, transparent, always-on-top panel that never steals focus and follows you across Spaces.
final class ClawdPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        isReleasedWhenClosed = false
        title = "Clawd"
        setAccessibilityRole(.window)
        setAccessibilityLabel("Clawd")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Wraps the SwiftUI stage and runs breathing as a Core Animation transform, so the render server does
/// the work and the SwiftUI timeline can stay paused.
final class BreathingContainerView: NSView {
    private var feet = CGPoint.zero
    private var asleep = false
    private var enabled = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `feet` is in this view's coordinates (y up), the pivot for breathing.
    func configure(feet: CGPoint, asleep: Bool, enabled: Bool) {
        guard feet != self.feet || asleep != self.asleep || enabled != self.enabled else { return }
        self.feet = feet
        self.asleep = asleep
        self.enabled = enabled
        restart()
    }

    private func restart() {
        guard let layer else { return }
        layer.removeAnimation(forKey: "breathe")
        layer.sublayerTransform = CATransform3DIdentity
        guard enabled else { return }
        let amount: CGFloat = asleep ? 0.03 : 0.016
        var t = CATransform3DMakeTranslation(feet.x, feet.y, 0)
        t = CATransform3DScale(t, 1 + amount * 0.35, 1 + amount, 1)
        t = CATransform3DTranslate(t, -feet.x, -feet.y, 0)
        let anim = CABasicAnimation(keyPath: "sublayerTransform")
        anim.fromValue = CATransform3DIdentity
        anim.toValue = t
        anim.duration = asleep ? 2.6 : 1.9
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.isRemovedOnCompletion = false
        layer.add(anim, forKey: "breathe")
    }
}

/// Receives clicks and drags on Clawd. The panel ignores the mouse everywhere except over his silhouette.
final class ClawdInteractionView: NSView {
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSPoint, CGVector) -> Void)?
    var onDragEnded: ((Double) -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?

    private var downScreen = NSPoint.zero
    private var dragging = false
    private var lastSample: (p: NSPoint, t: TimeInterval) = (.zero, 0)
    private var velocity = CGVector.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        downScreen = NSEvent.mouseLocation
        dragging = false
        lastSample = (downScreen, event.timestamp)
        velocity = .zero
    }

    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        if !dragging, hypot(p.x - downScreen.x, p.y - downScreen.y) > 3 {
            dragging = true
            onDragBegan?()
        }
        guard dragging else { return }
        let dt = max(0.001, event.timestamp - lastSample.t)
        let v = CGVector(dx: (p.x - lastSample.p.x) / dt, dy: (p.y - lastSample.p.y) / dt)
        velocity = CGVector(dx: velocity.dx * 0.45 + v.dx * 0.55, dy: velocity.dy * 0.45 + v.dy * 0.55)
        lastSample = (p, event.timestamp)
        onDragMoved?(NSPoint(x: p.x - downScreen.x, y: p.y - downScreen.y), velocity)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            dragging = false
            let idle = event.timestamp - lastSample.t
            let decay = exp(-max(0, idle) * 8)
            onDragEnded?(hypot(velocity.dx, velocity.dy) * decay)
        } else if event.clickCount >= 2 {
            onDoubleClick?()
        } else {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu?(event)
    }
}
