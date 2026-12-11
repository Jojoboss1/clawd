import SwiftUI
import ClawdCore

/// Hearts, notes, confetti, the cookie, sunglasses… Everything that pops up around Clawd.
enum PropRenderer {
    static func draw(_ props: [PropInstance], ctx: Ctx, view: CGAffineTransform,
                     body: CGAffineTransform, s: CGFloat, pose: Pose, time: Double) {
        for prop in props where prop.alpha > 0.01 && prop.scale > 0.01 {
            let inBody = prop.space == .body
            let center = CGPoint(x: prop.x, y: prop.y).applying(inBody ? body : view)
            let rotation = prop.rotation + (inBody ? pose[.rotation] : 0)
            let h = prop.size * s * prop.scale
            func g(_ content: GlyphImages.Content, _ color: UInt32, alpha: Double = 1, halo: Bool = false, glow: Bool = false) {
                glyph(content, color, ctx, center, h, rotation, prop.alpha * alpha, halo: halo, glow: glow)
            }

            switch prop.kind {
            case .heart: g(.symbol("heart.fill"), ClawdPalette.heart)
            case .note: g(.symbol("music.note"), 0x8C6BE8)
            case .note2: g(.symbol("music.quarternote.3"), 0x3FA9E0)
            case .question: g(.text("?"), 0x5A78F0, halo: true)
            case .exclamation: g(.text("!"), 0xF04848, halo: true)
            case .sparkle: g(.symbol("sparkle"), ClawdPalette.gold)
            case .star: g(.symbol("star.fill"), ClawdPalette.gold)
            case .glint: g(.symbol("sparkle"), 0xFFFFFF, glow: true)
            case .sweat: g(.symbol("drop.fill"), ClawdPalette.water)
            case .tear: g(.symbol("drop.fill"), ClawdPalette.water, alpha: 0.9)
            case let .text(string): g(.text(string), ClawdPalette.ink, halo: true)
            case .z: g(.text("z"), ClawdPalette.sleepyBlue, halo: true)
            case let .confetti(i): confetti(i, prop, ctx, center, s, rotation)
            case .cookie: cookie(prop, ctx, center, h, rotation)
            case .crumb:
                let r = max(0.6, h * 0.5)
                ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                         .color(.hex(0xC68A4E, prop.alpha)))
            case .puff: puff(prop, ctx, center, h)
            case .flag: flag(prop, ctx, center, h, rotation)
            case .sunglasses: sunglasses(prop, ctx, body: body, s: s)
            }
        }
    }

    // MARK: - Glyphs

    private static func glyph(_ content: GlyphImages.Content, _ color: UInt32, _ ctx: Ctx, _ c: CGPoint, _ h: CGFloat,
                              _ rotation: Double, _ alpha: Double, halo: Bool = false, glow: Bool = false) {
        let key = GlyphImages.Key(content: content, color: color, effect: halo ? .halo : glow ? .glow : .none)
        ctx.state { l in
            l.alpha(alpha)
            l.translate(c.x, c.y)
            l.rotate(degrees: -rotation)
            l.drawGlyph(key, fontSize: max(1, h * 1.28))
        }
    }

    private static func confetti(_ index: Int, _ prop: PropInstance, _ ctx: Ctx, _ c: CGPoint, _ s: CGFloat, _ rotation: Double) {
        let colors = ClawdPalette.confetti
        let color = colors[((index % colors.count) + colors.count) % colors.count]
        let tumble = cos(prop.age * (7 + Double(prop.seed % 5)) + Double(prop.seed))
        let w = 2.6 * s * prop.scale * prop.size / 2
        let h = 1.4 * s * prop.scale * prop.size / 2
        ctx.state { l in
            l.translate(c.x, c.y)
            l.rotate(degrees: -rotation)
            l.scale(1, max(0.15, abs(tumble)))
            l.fill(Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: h * 0.3),
                   .color(.hex(color, prop.alpha)))
        }
    }

    private static let cookieDough = CGGradient.make([.hex(0xE6B06E), .hex(0xC98B4A)])

    private static func cookie(_ prop: PropInstance, _ ctx: Ctx, _ c: CGPoint, _ h: CGFloat, _ rotation: Double) {
        let r = h / 2
        ctx.layer(opacity: prop.alpha, isolated: true) { k in
            k.translate(c.x, c.y)
            k.rotate(degrees: -rotation)
            let disc = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
            k.fill(disc, .radial(cookieDough, center: CGPoint(x: -r * 0.3, y: -r * 0.3), startRadius: 0, endRadius: r * 1.3))
            k.stroke(disc, .hex(0xA96C34), width: r * 0.08)
            let chips: [(CGFloat, CGFloat)] = [(-0.42, -0.3), (0.3, -0.45), (0.05, 0.1), (-0.3, 0.45), (0.5, 0.3)]
            for (x, y) in chips {
                let cr = r * 0.13
                k.fill(Path(ellipseIn: CGRect(x: x * r - cr, y: y * r - cr, width: 2 * cr, height: 2 * cr)), .color(.hex(0x5A3420)))
            }
            // Bites, taken from the top as the snack goes on.
            let bites: [(Double, CGFloat, CGFloat)] = [(0.42, -0.35, -0.95), (0.6, 0.35, -0.95), (0.78, 0, -0.75)]
            k.blend(.destinationOut)
            for (at, x, y) in bites where prop.progress > at {
                let br = r * 0.42
                k.fill(Path(ellipseIn: CGRect(x: x * r - br, y: y * r - br, width: 2 * br, height: 2 * br)), .color(.hex(0x000000)))
            }
        }
    }

    private static func puff(_ prop: PropInstance, _ ctx: Ctx, _ c: CGPoint, _ h: CGFloat) {
        let r = h * 0.38
        let blobs: [(CGFloat, CGFloat, CGFloat)] = [(-0.55, 0.1, 0.85), (0.5, 0.15, 0.8), (0, -0.25, 1), (0.05, 0.45, 0.7)]
        ctx.layer(opacity: prop.alpha * 0.92) { l in
            l.translate(c.x, c.y)
            var path = Path()
            for (x, y, k) in blobs {
                let br = r * k
                path.addEllipse(in: CGRect(x: x * r * 1.4 - br, y: y * r * 1.4 - br, width: 2 * br, height: 2 * br))
            }
            l.fill(path, .color(.hex(0xF7F4F0)))
            l.stroke(path, .hex(0xD8D2CB, 0.7), width: max(0.5, r * 0.08))
        }
    }

    private static func flag(_ prop: PropInstance, _ ctx: Ctx, _ c: CGPoint, _ h: CGFloat, _ rotation: Double) {
        ctx.layer(opacity: prop.alpha) { l in
            l.translate(c.x, c.y)
            l.rotate(degrees: -rotation)
            var stick = Path()
            stick.move(to: CGPoint(x: 0, y: h * 0.55))
            stick.addLine(to: CGPoint(x: 0, y: -h * 0.6))
            l.stroke(stick, .hex(0x8A5A3B), width: max(1, h * 0.07), cap: .round)
            var cloth = Path()
            let w = h * 0.7, fh = h * 0.42
            let top = -h * 0.58
            cloth.move(to: CGPoint(x: 0, y: top))
            for i in 0...12 {
                let u = Double(i) / 12
                cloth.addLine(to: CGPoint(x: w * u, y: top + sin(prop.age * 9 + u * 5) * h * 0.04 * u))
            }
            for i in (0...12).reversed() {
                let u = Double(i) / 12
                cloth.addLine(to: CGPoint(x: w * u, y: top + fh + sin(prop.age * 9 + u * 5 + 0.6) * h * 0.04 * u))
            }
            cloth.closeSubpath()
            l.fill(cloth, .color(.hex(0xFFFFFF)))
            l.stroke(cloth, .hex(0xCFC8C0), width: max(0.5, h * 0.03))
        }
    }

    /// Pixel shades sitting on the eyes (body space, so they follow every squash and tilt).
    private static func sunglasses(_ prop: PropInstance, _ ctx: Ctx, body: CGAffineTransform, s: CGFloat) {
        let k = prop.scale * prop.size
        let t = CGAffineTransform(scaleX: k, y: k)
            .concatenating(CGAffineTransform(translationX: prop.x, y: prop.y))
            .concatenating(body)
        var frame = Path()
        frame.addRoundedRect(in: CGRect(x: -24.6, y: -3.8, width: 12.8, height: 7.6), cornerSize: CGSize(width: 1.3, height: 1.3))
        frame.addRoundedRect(in: CGRect(x: 11.8, y: -3.8, width: 12.8, height: 7.6), cornerSize: CGSize(width: 1.3, height: 1.3))
        frame.addRect(CGRect(x: -12, y: 0.4, width: 24, height: 2.3))
        frame.addRect(CGRect(x: -27.2, y: 1.2, width: 2.8, height: 1.8))
        frame.addRect(CGRect(x: 24.4, y: 1.2, width: 2.8, height: 1.8))
        var shine = Path()
        for x in [-22.6, 13.8] {
            shine.move(to: CGPoint(x: x, y: 1.6))
            shine.addLine(to: CGPoint(x: x + 2.4, y: 1.6))
            shine.addLine(to: CGPoint(x: x + 4.6, y: -0.6))
            shine.addLine(to: CGPoint(x: x + 2.2, y: -0.6))
            shine.closeSubpath()
        }
        ctx.layer(opacity: prop.alpha) { l in
            l.fill(frame.applying(t), .color(.hex(0x16161B)))
            l.fill(shine.applying(t), .color(.hex(0xFFFFFF, 0.5)))
        }
    }
}
