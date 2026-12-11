import SwiftUI
import ClawdCore

/// Everything needed to draw one frame. Produced by `AnimationDirector.frame(at:)`.
struct RenderFrame {
    var pose = Pose.neutral
    var eyeStyle: EyeStyle = .normal
    var eyeAmount: Double = 0
    var props: [PropInstance] = []
    var time: Double = 0
}

/// Draws Clawd with Core Graphics (through `Ctx`). Pure: same frame in, same pixels out.
/// Used by the live view directly and by SwiftUI stills through `Canvas` + `withCGContext`.
struct ClawdRenderer {
    var palette: ClawdPalette

    typealias G = ClawdGeometry

    /// Maps the stage (design units, y up) into a view of `size`: centred, uniform scale, y down.
    static func stageTransform(for size: CGSize) -> (transform: CGAffineTransform, scale: CGFloat) {
        let st = G.stage
        let s = min(size.width / st.width, size.height / st.height)
        let ox = (size.width - st.width * s) / 2
        let oy = (size.height - st.height * s) / 2
        let t = CGAffineTransform(a: s, b: 0, c: 0, d: -s, tx: ox - st.minX * s, ty: oy + st.maxY * s)
        return (t, s)
    }

    func draw(_ f: RenderFrame, in ctx: Ctx, size: CGSize) {
        let (view, s) = Self.stageTransform(for: size)
        let p = f.pose
        let full = G.bodyTransform(p).concatenating(view)
        let pal = palette.tinted(p[.tint])
        let turn = cos(2 * .pi * p[.turn])

        drawGroundShadow(p, ctx: ctx, view: view, s: s)

        // Body: one gradient across every part so it reads as a single soft surface.
        let silhouette = G.silhouette(p).applying(full)
        let top = CGPoint(x: 0, y: 26).applying(full)
        let bottom = CGPoint(x: 0, y: -26).applying(full)
        ctx.layer(shadow: .init(color: .hex(0x000000, 0.22), radius: 1.6 * s, y: 1.1 * s)) { l in
            // Rim: a stroke under the fill. The fill hides its inner half and every seam between parts,
            // leaving a clean outline without a costly path union.
            l.stroke(silhouette, rimColor(pal), width: 1.1 * s, join: .round)
            l.fill(silhouette, .linear(.make([pal.top.cg(), pal.bottom.cg()]), start: top, end: bottom))
        }
        shade(silhouette, ctx: ctx, full: full, s: s)
        if turn < 0 { ctx.fill(silhouette, .color(.hex(0x000000, Self.twirlDarkness(turn)))) }

        // Face: hidden on the back half of a twirl.
        if turn > 0.08 {
            let faceAlpha = min(1, (turn - 0.08) / 0.3)
            ctx.layer(opacity: faceAlpha) { l in drawFace(f, in: l, full: full, s: s) }
        }

        PropRenderer.draw(f.props, ctx: ctx, view: view, body: full, s: s, pose: p, time: f.time)
    }

    private func rimColor(_ pal: ClawdPalette) -> CGColor { pal.rim.mix(pal.bottom, 0.3).cg() }

    /// The soft top-left highlight and the darker bottom, clipped to `path` (in body space via `full`).
    private func shade(_ path: Path, ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        ctx.state { l in
            l.clip(path)
            let hc = CGPoint(x: -12, y: 19).applying(full)
            l.fill(Path(ellipseIn: CGRect(x: hc.x - 30 * s, y: hc.y - 30 * s, width: 60 * s, height: 60 * s)),
                   .radial(Self.highlight, center: hc, startRadius: 0, endRadius: 26 * s))
            let a = CGPoint(x: 0, y: -3).applying(full)
            l.fill(path, .linear(Self.bottomShade, start: a, end: CGPoint(x: 0, y: -26).applying(full)))
        }
    }

    // MARK: - Pieces for the layered live view

    /// One body part filled and shaded exactly as it sits in the whole figure at rest.
    /// `darken` is the back-of-a-twirl shade (0 on the front); it darkens the whole context, so draw a
    /// part into a context of its own (or put its rim behind afterwards).
    func drawPartFill(_ part: Path, in ctx: Ctx, full: CGAffineTransform, s: CGFloat, darken: Double = 0) {
        let posed = part.applying(full)
        ctx.fill(posed, .linear(.make([palette.top.cg(), palette.bottom.cg()]),
                                start: CGPoint(x: 0, y: 26).applying(full), end: CGPoint(x: 0, y: -26).applying(full)))
        shade(posed, ctx: ctx, full: full, s: s)
        // Scale everything drawn so far, soft edges included, so overlapping parts show no seam.
        if darken > 0 {
            ctx.state { l in
                l.blend(.sourceAtop)
                l.fill(Path(CGRect(x: -1e4, y: -1e4, width: 2e4, height: 2e4)), .color(.hex(0x000000, darken)))
            }
        }
    }

    /// The darkening the back of a twirl gets, for a turn of `turn` (cosine of the spin angle).
    static func twirlDarkness(_ turn: Double) -> Double { turn < 0 ? 0.12 * -turn : 0 }

    /// One body part's outline, drawn under every fill so only the outer edge shows.
    func drawPartRim(_ part: Path, in ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        ctx.stroke(part.applying(full), rimColor(palette), width: 1.1 * s, join: .round)
    }

    /// The face alone: blush, eyes, brows and mouth.
    func drawFace(_ f: RenderFrame, in ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        let p = f.pose
        drawBlush(p, ctx: ctx, full: full, s: s)
        drawEye(left: true, f, ctx: ctx, full: full, s: s)
        drawEye(left: false, f, ctx: ctx, full: full, s: s)
        drawBrows(p, ctx: ctx, full: full, s: s)
        drawMouth(p, ctx: ctx, full: full, s: s)
    }

    /// The soft ground shadow at rest (no lift), for a layer that scales and fades it.
    func drawGround(in ctx: Ctx, center: CGPoint, s: CGFloat) {
        drawGroundShadow(Pose(), ctx: ctx, view: CGAffineTransform(translationX: center.x, y: center.y - (G.feetY - 0.4)), s: s)
    }

    private static let highlight = CGGradient.make([.hex(0xFFFFFF, 0.36), .hex(0xFFFFFF, 0)])
    private static let bottomShade = CGGradient.make([.hex(0x000000, 0), .hex(0x000000, 0.14)])

    // MARK: - Parts

    private func drawGroundShadow(_ p: Pose, ctx: Ctx, view: CGAffineTransform, s: CGFloat) {
        let lift = max(0, p[.bodyY])
        let k = 1 / (1 + lift / 16)
        let c = CGPoint(x: p[.bodyX], y: G.feetY - 0.4).applying(view)
        let w = 60 * s * k * (1 + p[.squashX] * 0.5)
        let h = 5.5 * s * k
        // A soft ellipse from a squashed radial gradient (cheaper than a blur).
        ctx.state { l in
            l.translate(c.x, c.y)
            l.scale(1, h / w)
            let r = w / 2 + 1.5 * s
            let g = CGGradient.make([.hex(0x000000, 0.19 * k), .hex(0x000000, 0.13 * k), .hex(0x000000, 0)], [0, 0.7, 1])
            l.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                   .radial(g, center: .zero, startRadius: 0, endRadius: r))
        }
    }

    private func drawBlush(_ p: Pose, ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        let amount = min(1, max(0, p[.blush]))
        guard amount > 0.01 else { return }
        let g = CGGradient.make([.hex(ClawdPalette.blush, 0.62 * amount), .hex(ClawdPalette.blush, 0.4 * amount),
                                 .hex(ClawdPalette.blush, 0)])
        for c in [G.blushL, G.blushR] {
            let center = c.applying(full)
            ctx.state { l in
                l.translate(center.x, center.y)
                l.scale(1, 0.5)
                let r = 5.2 * s
                l.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                       .radial(g, center: .zero, startRadius: 0, endRadius: r))
            }
        }
    }

    private func drawEye(left: Bool, _ f: RenderFrame, ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        let p = f.pose
        let base = left ? G.eyeCenterL : G.eyeCenterR
        let center = CGPoint(x: base.x + p[.gazeX], y: base.y + p[.gazeY])
        let k = max(0.1, 1 + (left ? p[.eyeScaleL] : p[.eyeScaleR]))
        let stretch = max(0.1, 1 + (left ? p[.eyeStretchL] : p[.eyeStretchR]))
        let lid = min(1, max(0, left ? p[.lidL] : p[.lidR]))
        let amount = f.eyeStyle == .normal ? 0 : min(1, max(0, f.eyeAmount))
        let eye = CGColor.hex(ClawdPalette.eye)

        // The classic tall eye, squeezing shut as another style takes over.
        let open = (1 - lid * 0.93) * (1 - amount)
        if open > 0.02 || amount < 0.98 {
            let w = G.eyeSize.width * k
            let h = max(0.75, G.eyeSize.height * k * stretch * open)
            let cy = center.y - G.eyeSize.height * k * 0.09 * (1 - open)
            let rect = CGRect(x: center.x - w / 2, y: cy - h / 2, width: w, height: h)
            ctx.fill(Path(roundedRect: rect, cornerRadius: min(w, h) * 0.48, style: .continuous).applying(full), .color(eye))
            let glint = max(0, 1 - lid * 1.9) * max(0, 1 - amount * 2)
            if glint > 0.02, h > 2.5 {
                let c1 = CGPoint(x: center.x - 1.05 * k, y: cy + h * 0.22)
                let c2 = CGPoint(x: center.x + 1.15 * k, y: cy - h * 0.26)
                ctx.fill(Path(ellipseIn: CGRect(x: c1.x - 1.05 * k, y: c1.y - 1.05 * k, width: 2.1 * k, height: 2.1 * k)).applying(full),
                         .color(.hex(0xFFFFFF, 0.95 * glint)))
                ctx.fill(Path(ellipseIn: CGRect(x: c2.x - 0.5 * k, y: c2.y - 0.5 * k, width: 1.0 * k, height: 1.0 * k)).applying(full),
                         .color(.hex(0xFFFFFF, 0.75 * glint)))
            }
        }

        guard amount > 0.01 else { return }
        let pop = 0.35 + 0.65 * Easing.backOut(1.6).apply(amount)
        let g = k * pop
        let local = CGAffineTransform(scaleX: g, y: g * (f.eyeStyle == .closed || f.eyeStyle == .happy ? 1 : stretch))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            .concatenating(full)
        let lw = 1.75 * s * g
        let ink = eye.alpha(amount)
        func line(_ path: Path, width: CGFloat = lw) {
            ctx.stroke(path.applying(local), ink, width: width, cap: .round, join: .round)
        }

        switch f.eyeStyle {
        case .normal:
            break
        case .happy:
            var path = Path()
            path.move(to: CGPoint(x: -2.9, y: -1.1))
            path.addQuadCurve(to: CGPoint(x: 2.9, y: -1.1), control: CGPoint(x: 0, y: 4.4))
            line(path)
        case .closed:
            var path = Path()
            path.move(to: CGPoint(x: -2.9, y: 0.6))
            path.addQuadCurve(to: CGPoint(x: 2.9, y: 0.6), control: CGPoint(x: 0, y: -2.8))
            line(path)
        case .squeeze:
            let d: CGFloat = left ? 1 : -1
            var path = Path()
            path.move(to: CGPoint(x: -2.3 * d, y: 2.7))
            path.addLine(to: CGPoint(x: 2.3 * d, y: 0))
            path.addLine(to: CGPoint(x: -2.3 * d, y: -2.7))
            line(path)
        case .heart:
            let heart = Self.heartPath.applying(CGAffineTransform(scaleX: 4.5, y: 4.5)).applying(local)
            ctx.fill(heart, .color(.hex(ClawdPalette.heart, amount)))
            let shine = Path(ellipseIn: CGRect(x: -2.6, y: 0.8, width: 1.5, height: 1.5)).applying(local)
            ctx.fill(shine, .color(.hex(0xFFFFFF, 0.85 * amount)))
        case .spiral:
            var path = Path()
            let turns = 2.2
            let spin = f.time * 7 * (left ? 1 : -1)
            for i in 0...60 {
                let u = Double(i) / 60
                let a = u * turns * 2 * .pi + spin
                let r = 0.25 + 3.0 * u
                let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            line(path, width: lw * 0.75)
        case .wide:
            ctx.fill(Path(ellipseIn: CGRect(x: -3.9, y: -3.9, width: 7.8, height: 7.8)).applying(local), .color(ink))
            ctx.fill(Path(ellipseIn: CGRect(x: -2.7, y: 0.4, width: 2.6, height: 2.6)).applying(local),
                     .color(.hex(0xFFFFFF, 0.95 * amount)))
            ctx.fill(Path(ellipseIn: CGRect(x: 1.0, y: -2.2, width: 1.2, height: 1.2)).applying(local),
                     .color(.hex(0xFFFFFF, 0.8 * amount)))
        case .star:
            let star = Self.starPath(outer: 4.1, inner: 1.75).applying(local)
            ctx.fill(star, .color(.hex(ClawdPalette.gold, amount)))
            ctx.stroke(star, eye.alpha(0.8 * amount), width: 0.55 * s * g, join: .round)
        case .dot:
            ctx.fill(Path(ellipseIn: CGRect(x: -1.35, y: -1.35, width: 2.7, height: 2.7)).applying(local), .color(ink))
        }
    }

    private func drawBrows(_ p: Pose, ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        let alpha = min(1, max(0, p[.browOpacity]))
        guard alpha > 0.01 else { return }
        for left in [true, false] {
            let cx = (left ? G.eyeCenterL.x : G.eyeCenterR.x) + p[.gazeX] * 0.4
            let cy = G.browY + p[.browY] + p[.gazeY] * 0.3
            let a = (left ? 1.0 : -1.0) * p[.browAngle] * .pi / 180
            let dx = cos(a) * 3.3, dy = sin(a) * 3.3
            var path = Path()
            path.move(to: CGPoint(x: cx - dx, y: cy - dy))
            path.addLine(to: CGPoint(x: cx + dx, y: cy + dy))
            ctx.stroke(path.applying(full), .hex(ClawdPalette.eye, alpha), width: 1.5 * s, cap: .round)
        }
    }

    private func drawMouth(_ p: Pose, ctx: Ctx, full: CGAffineTransform, s: CGFloat) {
        let alpha = min(1, max(0, p[.mouthOpacity]))
        guard alpha > 0.01 else { return }
        let w = max(1.5, 6.5 + p[.mouthWidth])
        let smile = max(-1.2, min(1.2, p[.mouthSmile]))
        let open = min(1, max(0, p[.mouthOpen]))
        let c = CGPoint(x: G.mouthCenter.x + p[.gazeX] * 0.35, y: G.mouthCenter.y + p[.gazeY] * 0.25)
        let cornerY = c.y + smile * 1.1
        let l = CGPoint(x: c.x - w / 2, y: cornerY)
        let r = CGPoint(x: c.x + w / 2, y: cornerY)
        let upperControl = CGPoint(x: c.x, y: c.y - smile * 3.2 + open * 0.8)
        let mouthColor = CGColor.hex(ClawdPalette.mouth)

        let draw = { (layer: Ctx) in
            if open > 0.02 {
                var mouth = Path()
                mouth.move(to: l)
                mouth.addQuadCurve(to: r, control: upperControl)
                let lowerControl = CGPoint(x: c.x, y: upperControl.y - open * 10.5 - 1)
                mouth.addQuadCurve(to: l, control: lowerControl)
                mouth.closeSubpath()
                let posed = mouth.applying(full)
                layer.fill(posed, .color(mouthColor))
                layer.state { inner in
                    inner.clip(posed)
                    let lowY = (upperControl.y + lowerControl.y) / 2
                    let tongue = Path(ellipseIn: CGRect(x: c.x - w * 0.3, y: lowY - 1.2, width: w * 0.6, height: 3.6 * open + 1))
                    inner.fill(tongue.applying(full), .color(.hex(ClawdPalette.tongue)))
                }
            }
            var lip = Path()
            lip.move(to: l)
            lip.addQuadCurve(to: r, control: upperControl)
            layer.stroke(lip.applying(full), mouthColor, width: 1.35 * s, cap: .round)
        }
        if alpha < 0.999 { ctx.layer(opacity: alpha, draw) } else { draw(ctx) }
    }

    // MARK: - Glyph paths (unit size, y up)

    static let heartPath: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -0.95))
        p.addCurve(to: CGPoint(x: -1, y: 0.25), control1: CGPoint(x: -0.35, y: -0.7), control2: CGPoint(x: -1, y: -0.32))
        p.addCurve(to: CGPoint(x: 0, y: 0.58), control1: CGPoint(x: -1, y: 0.82), control2: CGPoint(x: -0.38, y: 1.02))
        p.addCurve(to: CGPoint(x: 1, y: 0.25), control1: CGPoint(x: 0.38, y: 1.02), control2: CGPoint(x: 1, y: 0.82))
        p.addCurve(to: CGPoint(x: 0, y: -0.95), control1: CGPoint(x: 1, y: -0.32), control2: CGPoint(x: 0.35, y: -0.7))
        p.closeSubpath()
        return p
    }()

    static func starPath(outer: CGFloat, inner: CGFloat) -> Path {
        var p = Path()
        for i in 0..<10 {
            let a = Double(i) * .pi / 5 + .pi / 2
            let r = i.isMultiple(of: 2) ? outer : inner
            let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}
