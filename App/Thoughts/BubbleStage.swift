import AppKit
import QuartzCore
import SwiftUI

/// The thought cloud as a small Core Animation layer tree. The cloud, its shadow and the trailing dots are static
/// layers the render server draws; typing only redraws the text layer, and the springs run on the render server.
/// (As one SwiftUI view, every typed character re-rendered the whole cloud and its blurred shadow on the CPU.)
@MainActor
final class BubbleStage {
    /// Panel coordinates, y down, as the controller lays them out.
    struct Geometry {
        var panelSize = CGSize(width: 240, height: 160)
        var cloudRect = CGRect(x: 0, y: 0, width: 160, height: 60)
        var tail = CGPoint(x: 10, y: 120)
        var fontSize: CGFloat = 12.5
        var padding = CGSize(width: 16, height: 12)
    }

    let root = CALayer()
    private let dots: [CALayer] = (0..<3).map { _ in CALayer() }
    private let dotFills: [CAGradientLayer] = (0..<3).map { _ in CAGradientLayer() }
    /// Scales about the point of the cloud nearest Clawd's head.
    private let cloud = CALayer()
    /// Carries the cloud's shadow, cast from its outline.
    private let body = CALayer()
    private let fill = CAGradientLayer()
    private let fillMask = CAShapeLayer()
    private let text = BubbleTextLayer()
    private(set) var geometry = Geometry()

    /// A Core Animation shadow radius of 0.9× the old SwiftUI shadow radius matched its renders best.
    static let shadowScale = 0.9
    static let cloudColors = [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                              CGColor(srgbRed: 0xF5 / 255.0, green: 0xF1 / 255.0, blue: 0xEC / 255.0, alpha: 1)]

    init() {
        root.anchorPoint = .zero
        for (dot, dotFill) in zip(dots, dotFills) {
            dot.shadowColor = .black
            dot.shadowOpacity = 0.16
            dot.shadowRadius = 2 * Self.shadowScale
            dot.shadowOffset = CGSize(width: 0, height: -1)
            dotFill.colors = Self.cloudColors
            dotFill.startPoint = CGPoint(x: 0.5, y: 1)
            dotFill.endPoint = CGPoint(x: 0.5, y: 0)
            dotFill.masksToBounds = true
            dot.addSublayer(dotFill)
            root.addSublayer(dot)
        }
        body.shadowColor = .black
        body.shadowOpacity = 0.18
        body.shadowRadius = 6 * Self.shadowScale
        body.shadowOffset = CGSize(width: 0, height: -2)
        fill.colors = Self.cloudColors
        fill.mask = fillMask
        body.addSublayer(fill)
        cloud.addSublayer(body)
        cloud.addSublayer(text)
        root.addSublayer(cloud)
        for layer in [root, cloud, body, fill, fillMask, text] + dots + dotFills { layer.actions = Self.noActions }
        setHidden()
    }

    /// Nothing here animates by itself: every animation below is added explicitly.
    private static let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues:
        ["position", "bounds", "frame", "anchorPoint", "transform", "opacity", "hidden", "contents", "path",
         "shadowPath", "colors", "startPoint", "endPoint", "cornerRadius", "sublayers", "onOrderIn", "onOrderOut",
         "contentsScale", "mask"].map { ($0, NSNull()) })

    func setScale(_ scale: CGFloat) {
        for layer in [root, cloud, body, fill, fillMask, text] + dots + dotFills { layer.contentsScale = scale }
        text.setNeedsDisplay()
    }

    // MARK: - Layout

    func apply(_ g: Geometry) {
        geometry = g
        let size = g.panelSize, h = size.height
        func up(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: h - p.y) }
        func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }

        root.bounds = CGRect(origin: .zero, size: size)
        root.position = .zero

        let anchor = up(Self.edgePoint(g))
        cloud.bounds = root.bounds
        cloud.anchorPoint = CGPoint(x: anchor.x / max(1, size.width), y: anchor.y / max(1, size.height))
        cloud.position = anchor
        body.frame = cloud.bounds

        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        let outline = CloudShape().path(in: g.cloudRect).cgPath.copy(using: &flip) ?? CGPath(rect: .zero, transform: nil)
        body.shadowPath = outline
        let box = outline.boundingBoxOfPath.integral
        fill.frame = box
        fillMask.frame = fill.bounds
        var shift = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        fillMask.path = outline.copy(using: &shift)
        // The gradient runs over the cloud's rectangle, as SwiftUI's did, not over the bumps poking out of it.
        let rect = up(g.cloudRect)
        fill.startPoint = CGPoint(x: 0.5, y: (rect.maxY - box.minY) / max(1, box.height))
        fill.endPoint = CGPoint(x: 0.5, y: (rect.minY - box.minY) / max(1, box.height))

        text.frame = rect.insetBy(dx: g.padding.width, dy: 0)
        text.fontSize = g.fontSize

        for (i, (dot, dotFill)) in zip(dots, dotFills).enumerated() {
            let d = [4.6, 6.6, 9.2][i] * g.fontSize / 12.5
            let c = up(Self.dotPosition(i, g))
            dot.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            dot.position = c
            dot.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
            dotFill.frame = dot.bounds
            dotFill.cornerRadius = d / 2
        }
    }

    /// Where a line from the cloud's centre towards Clawd's head leaves the cloud.
    static func edgePoint(_ g: Geometry) -> CGPoint {
        let r = g.cloudRect
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = g.tail.x - c.x, dy = g.tail.y - c.y
        guard dx != 0 || dy != 0 else { return c }
        let tx = dx == 0 ? .infinity : (r.width / 2 - 6) / abs(dx)
        let ty = dy == 0 ? .infinity : (r.height / 2 - 4) / abs(dy)
        let t = min(tx, ty)
        return CGPoint(x: c.x + dx * t, y: c.y + dy * t)
    }

    /// Dots from small (near Clawd) to big (near the cloud).
    static func dotPosition(_ i: Int, _ g: Geometry) -> CGPoint {
        let a = edgePoint(g), b = g.tail
        let f = [0.86, 0.6, 0.3][i]
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    // MARK: - Text

    /// The whole phrase is laid out from the start (so nothing jumps); the unrevealed part is drawn clear.
    func setText(_ phrase: String, revealed: Int, fade: Bool = false) {
        if fade {
            let t = CATransition()
            t.type = .fade
            t.duration = 0.18
            text.add(t, forKey: "phrase")
        }
        text.phrase = phrase
        text.revealed = revealed
        text.setNeedsDisplay()
    }

    func setRevealed(_ revealed: Int) {
        guard revealed != text.revealed else { return }
        text.revealed = revealed
        text.setNeedsDisplay()
    }

    // MARK: - Showing and hiding

    /// At rest, out of sight: dots shrunk to nothing, the cloud small and transparent.
    func setHidden() {
        for layer in [cloud] + dots { layer.removeAllAnimations() }
        for dot in dots {
            dot.transform = CATransform3DMakeScale(0.01, 0.01, 1)
            dot.opacity = 0
        }
        cloud.transform = CATransform3DMakeScale(0.45, 0.45, 1)
        cloud.opacity = 0
    }

    /// Fully shown, without animating (for snapshots).
    func setShown() {
        for layer in [cloud] + dots { layer.removeAllAnimations() }
        for dot in dots {
            dot.transform = CATransform3DIdentity
            dot.opacity = 1
        }
        cloud.transform = CATransform3DIdentity
        cloud.opacity = 1
    }

    /// The dots pop out one by one towards the cloud, then the cloud springs up from the edge nearest Clawd.
    func animateIn(reduceMotion: Bool) {
        let now = CACurrentMediaTime()
        setShown()
        for (i, dot) in dots.enumerated() {
            let delay = Double(i) * 0.06
            if !reduceMotion {
                dot.add(Self.spring("transform.scale", from: 0.01, to: 1, duration: 0.32, bounce: 0.45, at: now + delay), forKey: "in")
            }
            dot.add(Self.basic("opacity", from: 0, to: 1, duration: 0.16, at: now + delay), forKey: "fade")
        }
        if !reduceMotion {
            cloud.add(Self.spring("transform.scale", from: 0.45, to: 1, duration: 0.42, bounce: 0.38, at: now + 0.16), forKey: "in")
        }
        cloud.add(Self.basic("opacity", from: 0, to: 1, duration: 0.2, at: now + 0.16), forKey: "fade")
    }

    /// The cloud puffs up and fades; the dots shrink back towards Clawd. Call `setHidden()` once it's done.
    func poof(reduceMotion: Bool) {
        let now = CACurrentMediaTime()
        let cloudScale = (cloud.presentation()?.value(forKeyPath: "transform.scale") as? Double) ?? 1
        let cloudOpacity = Double(cloud.presentation()?.opacity ?? cloud.opacity)
        cloud.removeAllAnimations()
        cloud.opacity = 0
        if !reduceMotion {
            cloud.transform = CATransform3DMakeScale(1.16, 1.16, 1)
            cloud.add(Self.basic("transform.scale", from: cloudScale, to: 1.16, duration: 0.2, at: now), forKey: "out")
        }
        cloud.add(Self.basic("opacity", from: cloudOpacity, to: 0, duration: 0.2, at: now), forKey: "fade")
        guard !reduceMotion else { return }
        for dot in dots {
            let scale = (dot.presentation()?.value(forKeyPath: "transform.scale") as? Double) ?? 1
            dot.removeAnimation(forKey: "in")
            dot.transform = CATransform3DMakeScale(0.01, 0.01, 1)
            dot.add(Self.spring("transform.scale", from: scale, to: 0.01, duration: 0.32, bounce: 0.45, at: now), forKey: "out")
        }
    }

    private static func spring(_ keyPath: String, from: Double, to: Double, duration: Double, bounce: Double,
                               at begin: CFTimeInterval) -> CAAnimation {
        let a = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
        a.keyPath = keyPath
        a.fromValue = from
        a.toValue = to
        a.duration = a.settlingDuration
        a.beginTime = begin
        a.fillMode = .backwards
        return a
    }

    private static func basic(_ keyPath: String, from: Double, to: Double, duration: Double,
                              at begin: CFTimeInterval) -> CAAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.beginTime = begin
        a.fillMode = .backwards
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return a
    }
}

/// A puffy cloud: a rounded core with circles walked around its edge.
nonisolated struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(rect.height * 0.24, 15)
        let inner = rect.insetBy(dx: r * 0.8, dy: r * 0.8)
        guard inner.width > 0, inner.height > 0 else { return Path(ellipseIn: rect) }
        path.addRoundedRect(in: inner, cornerSize: CGSize(width: min(inner.height / 2, r), height: min(inner.height / 2, r)))

        // Walk the inner rectangle's perimeter and drop bumps along it.
        let w = inner.width, h = inner.height
        let perimeter = 2 * (w + h)
        let count = max(8, Int((perimeter / (r * 1.25)).rounded()))
        for i in 0..<count {
            let d = perimeter * Double(i) / Double(count)
            var p: CGPoint
            if d < w { p = CGPoint(x: inner.minX + d, y: inner.minY) }
            else if d < w + h { p = CGPoint(x: inner.maxX, y: inner.minY + (d - w)) }
            else if d < 2 * w + h { p = CGPoint(x: inner.maxX - (d - w - h), y: inner.maxY) }
            else { p = CGPoint(x: inner.minX, y: inner.maxY - (d - 2 * w - h)) }
            let k = 0.92 + 0.16 * abs(sin(Double(i) * 2.3))
            path.addEllipse(in: CGRect(x: p.x - r * k, y: p.y - r * k, width: 2 * r * k, height: 2 * r * k))
        }
        return path
    }
}

/// The phrase, centred in the cloud. The only part of the bubble that redraws while it types.
nonisolated final class BubbleTextLayer: CALayer {
    /// Set on the main thread; Core Animation draws on the main thread too.
    nonisolated(unsafe) var phrase = ""
    nonisolated(unsafe) var revealed = 0
    nonisolated(unsafe) var fontSize: CGFloat = 12.5

    override init() {
        super.init()
        isOpaque = false
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        if let other = layer as? BubbleTextLayer {
            phrase = other.phrase
            revealed = other.revealed
            fontSize = other.fontSize
        }
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static let ink = NSColor(srgbRed: 0x3B / 255.0, green: 0x2A / 255.0, blue: 0x22 / 255.0, alpha: 1)

    static func font(size: CGFloat) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    override func draw(in ctx: CGContext) {
        nonisolated(unsafe) let cg = ctx   // used synchronously, on the thread that handed it to us
        let (phrase, revealed, fontSize, size) = (phrase, revealed, fontSize, bounds.size)
        MainActor.assumeIsolated {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineSpacing = 1
            let all = NSMutableAttributedString(string: phrase, attributes: [
                .font: Self.font(size: fontSize), .foregroundColor: NSColor.clear, .paragraphStyle: style])
            let cut = phrase.index(phrase.startIndex, offsetBy: min(max(0, revealed), phrase.count))
            all.addAttribute(.foregroundColor, value: Self.ink, range: NSRange(phrase.startIndex..<cut, in: phrase))
            let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            let height = ceil(all.boundingRect(with: CGSize(width: size.width, height: 1000), options: options).height)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
            all.draw(with: CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height), options: options)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

/// Hosts the bubble's layer tree in the click-through bubble panel.
final class BubbleView: NSView {
    let stage = BubbleStage()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.addSublayer(stage.root)
        setAccessibilityElement(false)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        stage.setScale(window?.backingScaleFactor ?? 2)
    }

    /// What VoiceOver reads while the bubble is up.
    func setSpokenPhrase(_ phrase: String?) {
        setAccessibilityElement(phrase != nil)
        setAccessibilityLabel(phrase.map { "Clawd is thinking: \($0)" })
    }
}
