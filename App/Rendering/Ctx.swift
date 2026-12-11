import AppKit
import SwiftUI

/// A small drawing context over Core Graphics, shaped like the parts of SwiftUI's `GraphicsContext` the
/// renderer uses. Core Graphics lets the live view draw straight into its layer, which costs a fraction
/// of sending every frame through SwiftUI. User space is y-down, like SwiftUI.
struct Ctx {
    let cg: CGContext

    enum Shading {
        case color(CGColor)
        case linear(CGGradient, start: CGPoint, end: CGPoint)
        case radial(CGGradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat)
    }

    struct Shadow {
        var color: CGColor
        var radius: CGFloat
        var x: CGFloat = 0
        var y: CGFloat = 0
    }

    // MARK: Painting

    func fill(_ path: CGPath, _ shading: Shading) {
        switch shading {
        case let .color(c):
            cg.setFillColor(c)
            cg.addPath(path)
            cg.fillPath()
        case let .linear(g, start, end):
            cg.saveGState()
            cg.addPath(path)
            cg.clip()
            cg.drawLinearGradient(g, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cg.restoreGState()
        case let .radial(g, center, r0, r1):
            cg.saveGState()
            cg.addPath(path)
            cg.clip()
            cg.drawRadialGradient(g, startCenter: center, startRadius: r0, endCenter: center, endRadius: r1,
                                  options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cg.restoreGState()
        }
    }

    func fill(_ path: Path, _ shading: Shading) { fill(path.cgPath, shading) }

    func stroke(_ path: Path, _ color: CGColor, width: CGFloat, cap: CGLineCap = .butt, join: CGLineJoin = .miter) {
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.setLineCap(cap)
        cg.setLineJoin(join)
        cg.addPath(path.cgPath)
        cg.strokePath()
    }

    // MARK: Groups and state

    /// Draws `body` as one group, composited with `opacity` and an optional shadow. Groups are offscreen
    /// passes, so a fully opaque group without a shadow is drawn straight through unless `isolated`
    /// (needed when `body` erases with a blend mode).
    func layer(opacity: Double = 1, shadow: Shadow? = nil, isolated: Bool = false, _ body: (Ctx) -> Void) {
        if shadow == nil, opacity >= 0.999, !isolated { state(body); return }
        cg.saveGState()
        cg.setAlpha(CGFloat(opacity))
        if let shadow { applyShadow(shadow) }
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        body(self)
        cg.endTransparencyLayer()
        cg.restoreGState()
    }

    /// Transforms, clips and blend modes made inside `body` are undone afterwards.
    func state(_ body: (Ctx) -> Void) {
        cg.saveGState()
        body(self)
        cg.restoreGState()
    }

    func translate(_ x: CGFloat, _ y: CGFloat) { cg.translateBy(x: x, y: y) }
    func scale(_ x: CGFloat, _ y: CGFloat) { cg.scaleBy(x: x, y: y) }
    func rotate(degrees: Double) { cg.rotate(by: CGFloat(degrees * .pi / 180)) }
    func clip(_ path: Path) { cg.addPath(path.cgPath); cg.clip() }
    func blend(_ mode: CGBlendMode) { cg.setBlendMode(mode) }
    /// Multiplies every following draw by `a`. Exact for a single draw; use `layer` for overlapping ones.
    func alpha(_ a: Double) { cg.setAlpha(CGFloat(a)) }

    /// Shadows are set in device space: convert our y-down user units into it.
    /// Shadow offsets ignore the CTM: they're in the context's base space, which is y-up in a bitmap
    /// context and y-down in SwiftUI's Canvas. The CTM maps user space onto that base space, so its
    /// y-scale says whether to flip the offset to keep it pointing the way user space does.
    private func applyShadow(_ s: Shadow) {
        let m = cg.ctm
        let k = hypot(m.a, m.b)
        let flip: CGFloat = m.d < 0 ? -1 : 1
        cg.setShadow(offset: CGSize(width: s.x * k, height: s.y * k * flip), blur: s.radius * k, color: s.color)
    }

    // MARK: Glyphs

    /// Draws a cached glyph image (a symbol or rounded heavy text, with its halo or glow baked in)
    /// centred at the origin, `fontSize` tall.
    func drawGlyph(_ glyph: GlyphImages.Key, fontSize: CGFloat) {
        guard let entry = GlyphImages.shared.image(for: glyph) else { return }
        let k = fontSize / GlyphImages.referenceSize
        let w = entry.size.width * k, h = entry.size.height * k
        cg.saveGState()
        cg.scaleBy(x: 1, y: -1)   // images draw y-up
        cg.interpolationQuality = .high
        cg.draw(entry.image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        cg.restoreGState()
    }
}

/// Glyphs rendered once at a large size and scaled down when drawn.
final class GlyphImages {
    static let shared = GlyphImages()
    static let referenceSize: CGFloat = 96

    enum Content: Hashable { case symbol(String), text(String) }
    /// A soft white halo (readable on any wallpaper) or a warm glow, rendered once instead of blurred per frame.
    enum Effect: Hashable { case none, halo, glow }
    struct Key: Hashable { var content: Content; var color: UInt32; var effect: Effect = .none }

    private var cache: [Key: (image: CGImage, size: CGSize)] = [:]

    func image(for key: Key) -> (image: CGImage, size: CGSize)? {
        if let hit = cache[key] { return hit }
        guard let made = make(key) else { return nil }
        if cache.count > 64 { cache.removeAll() }
        cache[key] = made
        return made
    }

    private func make(_ key: Key) -> (CGImage, CGSize)? {
        let color = NSColor(srgbRed: CGFloat((key.color >> 16) & 0xFF) / 255, green: CGFloat((key.color >> 8) & 0xFF) / 255,
                            blue: CGFloat(key.color & 0xFF) / 255, alpha: 1)
        let size = Self.referenceSize
        var image: NSImage
        switch key.content {
        case let .symbol(name):
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .heavy)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return nil }
            image = symbol
        case let .text(string):
            var font = NSFont.systemFont(ofSize: size, weight: .heavy)
            if let rounded = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: rounded, size: size) { font = f }
            let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
            let bounds = attributed.size()
            image = NSImage(size: CGSize(width: ceil(bounds.width) + 8, height: ceil(bounds.height) + 8), flipped: false) { _ in
                attributed.draw(at: CGPoint(x: 4, y: 4))
                return true
            }
        }
        // Same proportions as the old per-frame shadows: halo ≈ 7 % and glow ≈ 20 % of the font size.
        let shadow: NSShadow? = switch key.effect {
        case .none: nil
        case .halo: Self.shadow(radius: size * 0.07, color: NSColor(white: 1, alpha: 0.9))
        case .glow: Self.shadow(radius: size * 0.195, color: NSColor(srgbRed: 1, green: 0.957, blue: 0.761, alpha: 1))
        }
        if let shadow {
            let pad = ceil(shadow.shadowBlurRadius * 1.6)
            let inner = image
            image = NSImage(size: CGSize(width: inner.size.width + pad * 2, height: inner.size.height + pad * 2), flipped: false) { _ in
                shadow.set()
                inner.draw(in: CGRect(x: pad, y: pad, width: inner.size.width, height: inner.size.height))
                return true
            }
        }
        // Rasterise at 2× so scaled-down drawing stays crisp.
        let pixels = CGSize(width: image.size.width * 2, height: image.size.height * 2)
        var rect = CGRect(origin: .zero, size: pixels)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let rep else { return nil }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = rep.cgImage ?? image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return (cg, image.size)
    }

    private static func shadow(radius: CGFloat, color: NSColor) -> NSShadow {
        let s = NSShadow()
        s.shadowBlurRadius = radius
        s.shadowOffset = .zero
        s.shadowColor = color
        return s
    }
}

// MARK: - Colours

extension RGB {
    func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }
}

extension CGColor {
    static func hex(_ hex: UInt32, _ alpha: Double = 1) -> CGColor { RGB(hex).cg(alpha) }
    static let clawdWhite = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    func alpha(_ a: Double) -> CGColor { copy(alpha: alpha * a) ?? self }
}

extension CGGradient {
    static func make(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
    }
}
