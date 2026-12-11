import AppKit
import SwiftUI
import ClawdCore

/// The live Clawd. A display link ticks only while something moves; when he's still, nothing runs.
/// Each tick hands the frame to `ClawdLayerStage`, which moves pre-rendered body parts on the GPU.
final class ClawdLiveView: NSView {
    private let director: AnimationDirector
    private let settings: AppSettings
    private let stage = ClawdLayerStage()
    private var link: CADisplayLink?
    private var appliedInterval: Double = 0

    init(frame: NSRect, director: AnimationDirector, settings: AppSettings) {
        self.director = director
        self.settings = settings
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.addSublayer(stage.root)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Clawd")
        setAccessibilityHelp("Click to see your Claude and ChatGPT usage. Drag to move.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    override func layout() {
        super.layout()
        render()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        render()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        appliedInterval = 0
        directorChanged()
    }

    /// Called by the director whenever it starts or stops animating, changes rate, or wants one redraw.
    func directorChanged() {
        render()
        guard let link else { return }
        link.isPaused = !director.isAnimating
        if director.frameInterval != appliedInterval {
            appliedInterval = director.frameInterval
            let fps = Float((1 / max(1.0 / 120, appliedInterval)).rounded())
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(fps, 15), maximum: fps, preferred: fps)
        }
    }

    @objc private func tick(_ link: CADisplayLink) { render() }

    private static let logFPS = ProcessInfo.processInfo.environment["CLAWD_LOG"] != nil
    private var frames = 0
    private var countStart = 0.0

    private func render() {
        guard bounds.width > 0 else { return }
        let t = AnimationDirector.now
        if Self.logFPS {
            frames += 1
            if t - countStart >= 2 {
                FileHandle.standardError.write("fps: \(frames / 2) \(stage.stats)\n".data(using: .utf8)!)
                frames = 0; countStart = t
                stage.stats = .init()
            }
        }
        stage.update(director.frame(at: t), palette: ClawdPalette.from(settings.palette), size: bounds.size,
                     backingScale: window?.backingScaleFactor ?? 2)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

/// Clawd as a small tree of Core Animation layers. Body parts are rendered once into bitmaps and then
/// only moved, so the GPU does the per-frame work; the arms, face and props are small Core Graphics
/// layers, redrawn only when they change. Everything is drawn by `ClawdRenderer`, which also draws every
/// still, so the two always match (`Clawd --layer-check` renders them side by side).
/// The angry red tint and the back-of-a-twirl shade come in 24 steps each, rendered on first use and kept.
@MainActor
final class ClawdLayerStage {
    typealias G = ClawdGeometry

    /// The root fills the host view; y points up like design space.
    let root = CALayer()
    private let groundWorld = CALayer()   // design units → view
    private let ground = CALayer()
    private let caster = CALayer()        // casts the body's drop shadow, in view points
    private let world = CALayer()         // design units → view
    private let figure = CALayer()        // the body transform
    private let rims = CALayer()
    private let fills = CALayer()
    private var rimParts: [CALayer] = []
    private var fillParts: [CALayer] = []
    /// Quantised tint and twirl shade: a "look" is one set of part bitmaps.
    private struct Look: Hashable { var red = 0, dark = 0 }
    private static let lookSteps = 24.0
    private var looks: [Look: [(fill: CGImage?, rim: CGImage?)]] = [:]
    private var currentLook: Look?
    /// Each part's frame at rest, in design units.
    private var restRects: [CGRect] = []
    private let face = ClawdDrawLayer(flipped: false)
    /// Props. View space, y down.
    private let overlay = ClawdDrawLayer(flipped: true)

    private enum Part: CaseIterable {
        case leg0, leg1, leg2, leg3, body   // back to front: the body hides the legs' tops
    }
    /// The arms are small drawn layers behind the body, redrawn only while they move, so their shading
    /// follows them (a raised arm catches the light like the rest of the body).
    private let arms = [ClawdDrawLayer(flipped: false), ClawdDrawLayer(flipped: false)]
    private var armKeys: [[Double]] = [[], []]
    private static func armRect(right: Bool) -> CGRect {
        let pivot = CGPoint(x: G.armPivot.x * (right ? 1 : -1), y: G.armPivot.y)
        return CGRect(x: pivot.x - 24, y: pivot.y - 24, width: 48, height: 48)
    }

    private var art: (palette: ClawdPalette, size: CGSize, scale: CGFloat)?
    private var faceKey: [Double] = []
    private var overlayDrawn = false
    private var frame = RenderFrame()
    private var palette = ClawdPalette.classic
    struct Stats: CustomStringConvertible {
        var faceDraws = 0, overlayDraws = 0, bakes = 0
        var description: String { "face \(faceDraws) overlay \(overlayDraws) bakes \(bakes)" }
    }
    var stats = Stats()

    /// Body space covered by the face layer: the whole body plus a little room.
    private static let faceRect = G.body.insetBy(dx: -2, dy: -2)

    init() {
        let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(),
                                             "contents": NSNull(), "opacity": NSNull(), "hidden": NSNull(),
                                             "sublayerTransform": NSNull(), "shadowOffset": NSNull(), "shadowRadius": NSNull()]
        for l in [root, groundWorld, ground, caster, world, figure, rims, fills, face, overlay] + arms as [CALayer] {
            l.actions = noActions
            l.isOpaque = false
        }
        for l in [groundWorld, world, figure, rims, fills] {
            l.anchorPoint = .zero
            l.bounds = .zero
        }
        root.anchorPoint = .zero
        caster.anchorPoint = .zero
        root.addSublayer(groundWorld)
        groundWorld.addSublayer(ground)
        root.addSublayer(caster)
        caster.addSublayer(world)
        world.addSublayer(figure)
        figure.addSublayer(rims)
        figure.addSublayer(fills)
        figure.addSublayer(face)
        root.addSublayer(overlay)
        for arm in arms { fills.addSublayer(arm) }
        for _ in Part.allCases {
            let r = CALayer(), f = CALayer()
            r.actions = noActions; f.actions = noActions
            rims.addSublayer(r); fills.addSublayer(f)
            rimParts.append(r); fillParts.append(f)
        }
        for (i, arm) in arms.enumerated() {
            let right = i == 1
            arm.render = { [unowned self] cg, _ in
                let r = Self.armRect(right: right)
                let p = frame.pose
                let path = G.armPath(right: right, raise: p[right ? .armR : .armL], scale: p[right ? .armScaleR : .armScaleL])
                let renderer = ClawdRenderer(palette: palette.tinted(p[.tint]))
                let full = CGAffineTransform(translationX: -r.minX, y: -r.minY)
                let ctx = Ctx(cg: cg)
                renderer.drawPartFill(path, in: ctx, full: full, s: 1,
                                      darken: ClawdRenderer.twirlDarkness(cos(2 * .pi * p[.turn])))
                // The rim goes behind the fill, as in the whole figure.
                ctx.state { l in
                    l.blend(.destinationOver)
                    renderer.drawPartRim(path, in: l, full: full, s: 1)
                }
            }
        }
        caster.shadowColor = CGColor(gray: 0, alpha: 1)
        caster.shadowOpacity = 0.22
        face.render = { [unowned self] cg, _ in
            let r = Self.faceRect
            ClawdRenderer(palette: palette).drawFace(frame, in: Ctx(cg: cg),
                                                     full: CGAffineTransform(translationX: -r.minX, y: -r.minY), s: 1)
        }
        overlay.render = { [unowned self] cg, size in
            let (view, s) = ClawdRenderer.stageTransform(for: size)
            let p = frame.pose
            PropRenderer.draw(frame.props, ctx: Ctx(cg: cg), view: view,
                              body: G.bodyTransform(p).concatenating(view), s: s, pose: p, time: frame.time)
        }
    }

    func update(_ f: RenderFrame, palette: ClawdPalette, size: CGSize, backingScale: CGFloat) {
        frame = f
        self.palette = palette
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Design space (y up) → view points (y up): centred, uniform scale.
        let st = G.stage
        let s = min(size.width / st.width, size.height / st.height)
        let view = CGAffineTransform(a: s, b: 0, c: 0, d: s,
                                     tx: (size.width - st.width * s) / 2 - st.minX * s,
                                     ty: (size.height - st.height * s) / 2 - st.minY * s)
        root.frame = CGRect(origin: .zero, size: size)
        caster.frame = root.bounds
        overlay.frame = root.bounds
        overlay.contentsScale = backingScale

        if !f.props.isEmpty {
            overlay.setNeedsDisplay()
            overlayDrawn = true
            stats.overlayDraws += 1
        } else if overlayDrawn {
            overlay.contents = nil
            overlayDrawn = false
        }

        let pixel = s * backingScale
        if art == nil || art!.palette != palette || art!.size != size || art!.scale != backingScale {
            bake(pixelsPerUnit: pixel)
            art = (palette, size, backingScale)
            faceKey = []
            armKeys = [[], []]
        }
        groundWorld.setAffineTransform(view)
        world.setAffineTransform(view)
        caster.shadowOffset = CGSize(width: 0, height: -1.1 * s)
        caster.shadowRadius = 1.6 * s * 0.5   // a Core Animation radius is about half a Core Graphics blur

        let p = f.pose
        figure.setAffineTransform(G.bodyTransform(p))
        let turn = cos(2 * .pi * p[.turn])
        let dark = ClawdRenderer.twirlDarkness(turn)
        let look = Look(red: Int((min(1, max(0, p[.tint])) * Self.lookSteps).rounded()),
                        dark: Int((dark / 0.12 * Self.lookSteps).rounded()))
        if look != currentLook { show(look, pixelsPerUnit: pixel) }
        // The face shows only on the front half of a twirl.
        face.isHidden = turn <= 0.08
        face.opacity = Float(min(1, (turn - 0.08) / 0.3))

        // Ground shadow: shrinks and fades as he leaves the floor.
        let k = 1 / (1 + max(0, p[.bodyY]) / 16)
        ground.position = CGPoint(x: p[.bodyX], y: G.feetY - 0.4)
        ground.setAffineTransform(CGAffineTransform(scaleX: k * (1 + p[.squashX] * 0.5), y: k))
        ground.opacity = Float(k)

        let lifts: [Channel] = [.leg0, .leg1, .leg2, .leg3]
        for (i, part) in Part.allCases.enumerated() {
            let t: CGAffineTransform = switch part {
            case .leg0, .leg1, .leg2, .leg3:
                // Lifting a leg slides it up under the body: the same outline as shortening it.
                CGAffineTransform(translationX: 0, y: max(0, p[lifts[i]]))
            case .body: .identity
            }
            guard i < restRects.count else { continue }
            place(rimParts[i], rest: restRects[i], t)
            place(fillParts[i], rest: restRects[i], t)
        }

        for (i, arm) in arms.enumerated() {
            let key = (i == 1 ? [p[.armR], p[.armScaleR]] : [p[.armL], p[.armScaleL]]) + [p[.tint], dark]
            if key != armKeys[i] {
                armKeys[i] = key
                arm.setNeedsDisplay()
            }
        }

        // The face redraws only when something on it changes.
        var key = Array(p.values[Channel.gazeX.rawValue...Channel.blush.rawValue])
        key.append(Double(f.eyeStyle.hashValue))
        key.append(f.eyeAmount)
        if f.eyeStyle == .spiral { key.append(f.time) }
        if key != faceKey {
            faceKey = key
            face.setNeedsDisplay()
            stats.faceDraws += 1
        }
    }

    /// Draws pending layers immediately (for snapshots, which render the tree outside a display cycle).
    func displayNow() {
        for arm in arms { arm.displayIfNeeded() }
        face.displayIfNeeded()
        overlay.displayIfNeeded()
    }

    /// Moves a part from its rest frame by `t`: the layer turns about its centre, which `t` carries along.
    private func place(_ l: CALayer, rest: CGRect, _ t: CGAffineTransform) {
        l.position = CGPoint(x: rest.midX, y: rest.midY).applying(t)
        var linear = t
        linear.tx = 0; linear.ty = 0
        l.setAffineTransform(linear)
    }

    /// Clawd's rest shapes, back to front.
    private static let partPaths: [Path] = Part.allCases.map { part in
        switch part {
        case .leg0: G.legPath(0, lift: 0)
        case .leg1: G.legPath(1, lift: 0)
        case .leg2: G.legPath(2, lift: 0)
        case .leg3: G.legPath(3, lift: 0)
        case .body: G.bodyPath()
        }
    }

    /// Lays out every layer for the screen's pixel density and renders the ground shadow; part bitmaps
    /// follow in `show`.
    private func bake(pixelsPerUnit k: CGFloat) {
        looks = [:]
        currentLook = nil
        restRects = Self.partPaths.map { path in
            let r = Self.pixelAligned(path.boundingRect.insetBy(dx: -1, dy: -1), k)
            return r
        }
        for (i, r) in restRects.enumerated() {
            for l in [fillParts[i], rimParts[i]] {
                l.bounds = CGRect(origin: .zero, size: r.size)
                l.contentsScale = k
            }
        }
        for (i, arm) in arms.enumerated() {
            let r = Self.armRect(right: i == 1)
            arm.bounds = CGRect(origin: .zero, size: r.size)
            arm.position = CGPoint(x: r.midX, y: r.midY)
            arm.contentsScale = k
        }
        let r = Self.faceRect
        face.bounds = CGRect(origin: .zero, size: r.size)
        face.position = CGPoint(x: r.midX, y: r.midY)
        face.contentsScale = k
        // The ground shadow at rest, centred on its layer.
        let gr = Self.pixelAligned(CGRect(x: -33, y: -4, width: 66, height: 8), k)
        ground.contents = Self.image(gr, k) { ctx, full in
            ClawdRenderer(palette: palette).drawGround(in: ctx, center: CGPoint(x: 0, y: 0).applying(full), s: 1)
        }
        ground.bounds = CGRect(origin: .zero, size: gr.size)
        ground.contentsScale = k
        ground.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    }

    /// Puts one tint/shade step's bitmaps on the parts, rendering them the first time it's needed.
    private func show(_ look: Look, pixelsPerUnit k: CGFloat) {
        if looks[look] == nil {
            let renderer = ClawdRenderer(palette: palette.tinted(Double(look.red) / Self.lookSteps))
            let darken = Double(look.dark) / Self.lookSteps * 0.12
            looks[look] = zip(Self.partPaths, restRects).map { path, r in
                (Self.image(r, k) { ctx, full in renderer.drawPartFill(path, in: ctx, full: full, s: 1, darken: darken) },
                 Self.image(r, k) { ctx, full in renderer.drawPartRim(path, in: ctx, full: full, s: 1) })
            }
            stats.bakes += 1
        }
        guard let art = looks[look] else { return }
        for (i, a) in art.enumerated() {
            fillParts[i].contents = a.fill
            rimParts[i].contents = a.rim
        }
        currentLook = look
    }

    /// Grows `rect` to whole pixels, so a bitmap maps 1:1 onto the screen.
    private static func pixelAligned(_ rect: CGRect, _ k: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: rect.minY, width: ceil(rect.width * k) / k, height: ceil(rect.height * k) / k)
    }

    /// Renders `draw` into a bitmap covering `r` (design units) at `k` pixels per unit.
    private static func image(_ r: CGRect, _ k: CGFloat, _ draw: (Ctx, CGAffineTransform) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int((r.width * k).rounded()), height: Int((r.height * k).rounded()),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: k, y: k)
        // Bitmap contexts are y-up, like design space; the drawing helpers expect a y-down `full`.
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        draw(Ctx(cg: ctx), CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -r.minX, ty: r.maxY))
        return ctx.makeImage()
    }
}

/// A layer whose contents come from `render`. `flipped` gives it a y-down space like a view's.
nonisolated final class ClawdDrawLayer: CALayer {
    /// Set once on the main thread; Core Animation draws on the main thread too.
    nonisolated(unsafe) var render: (@MainActor (CGContext, CGSize) -> Void)?
    private let flipped: Bool

    init(flipped: Bool) {
        self.flipped = flipped
        super.init()
        isOpaque = false
        contentsFormat = .RGBA8Uint
    }

    override init(layer: Any) {
        flipped = (layer as? ClawdDrawLayer)?.flipped ?? false
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(in ctx: CGContext) {
        if flipped {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        let size = bounds.size
        guard let render else { return }
        nonisolated(unsafe) let cg = ctx   // used synchronously, on the thread that handed it to us
        MainActor.assumeIsolated { render(cg, size) }
    }
}

/// Renders a fixed frame, for the usage header, About, the contact sheet and the app icon.
struct ClawdStillView: View {
    var frame: RenderFrame
    var palette: ClawdPalette = .classic

    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { cg in
                ClawdRenderer(palette: palette).draw(frame, in: Ctx(cg: cg), size: size)
            }
        }
    }
}
