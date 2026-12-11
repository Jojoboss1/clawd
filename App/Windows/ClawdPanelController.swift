import AppKit
import SwiftUI
import ClawdCore

/// Owns Clawd's floating panel: placement, size, dragging, hit testing and mouse tracking.
final class ClawdPanelController {
    let panel: ClawdPanel
    let interaction: ClawdInteractionView
    private let container: BreathingContainerView
    private let liveView: ClawdLiveView
    private let director: AnimationDirector
    private let settings: AppSettings

    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: ((Double) -> Void)?
    var onLongHover: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    var onMoved: (() -> Void)?

    private var monitors: [Any] = []
    private var dragStartOrigin = NSPoint.zero
    private(set) var isDragging = false
    private var hovering = false
    private var hoverTask: Task<Void, Never>?
    private var asleep = false

    private var scale: CGFloat { settings.size.scale }
    private static let stage = ClawdGeometry.stage

    /// Redraw now (palette change and the like).
    func redraw() { liveView.directorChanged() }

    init(director: AnimationDirector, settings: AppSettings) {
        self.director = director
        self.settings = settings
        let size = Self.panelSize(for: settings.size.scale)
        panel = ClawdPanel(size: size)
        container = BreathingContainerView(frame: NSRect(origin: .zero, size: size))
        liveView = ClawdLiveView(frame: container.bounds, director: director, settings: settings)
        liveView.autoresizingMask = [.width, .height]
        interaction = ClawdInteractionView(frame: container.bounds)
        interaction.autoresizingMask = [.width, .height]
        container.addSubview(liveView)
        container.addSubview(interaction)
        panel.contentView = container
        panel.ignoresMouseEvents = true

        interaction.onClick = { [weak self] in self?.onClick?() }
        interaction.onDoubleClick = { [weak self] in self?.onDoubleClick?() }
        interaction.onDragBegan = { [weak self] in self?.beginDrag() }
        interaction.onDragMoved = { [weak self] delta, velocity in self?.drag(by: delta, velocity: velocity) }
        interaction.onDragEnded = { [weak self] speed in self?.endDrag(speed: speed) }
        interaction.onContextMenu = { [weak self] event in self?.onContextMenu?(event) }

        place(feet: savedFeet() ?? defaultFeet())
        updateBreathing()
    }

    static func panelSize(for scale: CGFloat) -> NSSize {
        NSSize(width: (stage.width * scale).rounded(), height: (stage.height * scale).rounded())
    }

    // MARK: - Showing

    func show() {
        panel.orderFrontRegardless()
        installMonitors()
    }

    func hide() {
        panel.orderOut(nil)
        removeMonitors()
    }

    var isVisible: Bool { panel.isVisible }

    // MARK: - Geometry

    /// Design point (y up) → screen point.
    func screenPoint(design p: CGPoint, pose: Pose = .neutral) -> NSPoint {
        let size = panel.frame.size
        let (view, _) = ClawdRenderer.stageTransform(for: size)
        let v = p.applying(ClawdGeometry.bodyTransform(pose).concatenating(view))
        return NSPoint(x: panel.frame.minX + v.x, y: panel.frame.minY + size.height - v.y)
    }

    var feetScreenPoint: NSPoint { screenPoint(design: CGPoint(x: 0, y: ClawdGeometry.feetY)) }
    var headTopScreenPoint: NSPoint { screenPoint(design: ClawdGeometry.headTop) }
    var eyesScreenPoint: NSPoint { screenPoint(design: CGPoint(x: 0, y: ClawdGeometry.eyeCenterR.y)) }

    /// Clawd's body in the interaction view's coordinates, for anchoring the usage popover.
    var bodyRectInView: NSRect {
        let bl = screenPoint(design: CGPoint(x: -33, y: -26))
        let tr = screenPoint(design: CGPoint(x: 33, y: 26))
        return NSRect(x: bl.x - panel.frame.minX, y: bl.y - panel.frame.minY, width: tr.x - bl.x, height: tr.y - bl.y)
    }

    var bodyRectOnScreen: NSRect {
        let r = bodyRectInView
        return r.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
    }

    func isOverClawd(_ screen: NSPoint) -> Bool {
        guard panel.isVisible, panel.frame.contains(screen) else { return false }
        let size = panel.frame.size
        let viewPoint = CGPoint(x: screen.x - panel.frame.minX, y: size.height - (screen.y - panel.frame.minY))
        let (view, _) = ClawdRenderer.stageTransform(for: size)
        let pose = director.currentPose
        let path = ClawdGeometry.silhouette(pose).applying(ClawdGeometry.bodyTransform(pose).concatenating(view))
        if path.contains(viewPoint) { return true }
        // A little slack around the edges so the arms and legs are easy to grab.
        let slack = 2.5 * scale
        return [CGPoint(x: slack, y: 0), CGPoint(x: -slack, y: 0), CGPoint(x: 0, y: slack), CGPoint(x: 0, y: -slack)]
            .contains { path.contains(CGPoint(x: viewPoint.x + $0.x, y: viewPoint.y + $0.y)) }
    }

    // MARK: - Placement

    private var feetOffset: CGFloat { (ClawdGeometry.feetY - Self.stage.minY) * scale }

    func place(feet: NSPoint) {
        let size = Self.panelSize(for: scale)
        let origin = NSPoint(x: (feet.x - size.width / 2).rounded(), y: (feet.y - feetOffset).rounded())
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        onMoved?()
    }

    func applySize() {
        let feet = feetScreenPoint
        place(feet: clampFeet(feet))
        updateBreathing()
    }

    func updateBreathing(asleep: Bool? = nil) {
        if let asleep { self.asleep = asleep }
        container.configure(feet: CGPoint(x: panel.frame.width / 2, y: feetOffset),
                            asleep: self.asleep,
                            enabled: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func defaultFeet() -> NSPoint {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: vf.maxX - 33 * scale - 48, y: vf.minY + 6)
    }

    private func savedFeet() -> NSPoint? {
        let d = UserDefaults.standard
        guard d.object(forKey: "clawd.feetX") != nil else { return nil }
        let p = NSPoint(x: d.double(forKey: "clawd.feetX"), y: d.double(forKey: "clawd.feetY"))
        guard NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(p) }) else { return nil }
        return p
    }

    private func saveFeet() {
        let p = feetScreenPoint
        UserDefaults.standard.set(p.x, forKey: "clawd.feetX")
        UserDefaults.standard.set(p.y, forKey: "clawd.feetY")
    }

    /// Keeps Clawd's body on the screen under the mouse (or the screen he is on).
    private func clampFeet(_ feet: NSPoint) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.screens.first { $0.frame.contains(feet) }
            ?? NSScreen.main
        guard let f = screen?.frame else { return feet }
        let half = 30 * scale
        return NSPoint(x: min(max(feet.x, f.minX + half), f.maxX - half),
                       y: min(max(feet.y, f.minY - 2 * scale), f.maxY - 48 * scale))
    }

    func screensChanged() {
        place(feet: savedFeet() ?? clampFeet(feetScreenPoint))
    }

    // MARK: - Dragging

    private func beginDrag() {
        isDragging = true
        dragStartOrigin = panel.frame.origin
        hoverTask?.cancel()
        onDragBegan?()
    }

    private func drag(by delta: NSPoint, velocity: CGVector) {
        let size = panel.frame.size
        let origin = NSPoint(x: dragStartOrigin.x + delta.x, y: dragStartOrigin.y + delta.y)
        let feet = clampFeet(NSPoint(x: origin.x + size.width / 2, y: origin.y + feetOffset))
        panel.setFrameOrigin(NSPoint(x: feet.x - size.width / 2, y: feet.y - feetOffset))
        director.dragMoved(velocity: velocity)
        onMoved?()
    }

    private func endDrag(speed: Double) {
        isDragging = false
        saveFeet()
        onDragEnded?(speed)
        onMoved?()
    }

    // MARK: - Mouse tracking (gaze, click-through, hover)

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.mouseMoved()
            return event
        }) {
            monitors.append(l)
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func mouseMoved() {
        let mouse = NSEvent.mouseLocation
        director.mouseMoved(to: mouse, eyes: eyesScreenPoint)
        guard !isDragging else { return }
        let over = isOverClawd(mouse)
        if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
        if over != hovering {
            hovering = over
            hoverTask?.cancel()
            if over {
                hoverTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.6))
                    guard !Task.isCancelled, let self, self.hovering, !self.isDragging else { return }
                    self.onLongHover?()
                }
            }
        }
    }
}
