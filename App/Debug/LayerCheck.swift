import AppKit
import Metal
import ClawdCore

/// Renders the same frames with the whole-frame renderer (top row) and the layered live view (bottom row,
/// composited on the GPU as on screen), so the two can be compared by eye.   Clawd --layer-check ~/Desktop/layers.png
enum LayerCheck {
    static func write(to url: URL) {
        let frames: [RenderFrame] = [
            RenderFrame(),
            ContactSheet.frame(.wave, at: 0.67),
            ContactSheet.frame(.happyBounce, at: 0.35),
            ContactSheet.frame(.loveStruck, at: 1.1),
            ContactSheet.frame(.coolShades, at: 1.2),
            ContactSheet.frame(.flex, at: 0.8),
            ContactSheet.frame(.dizzy, at: 0.9),
            ContactSheet.frame(.grumpy, at: 0.75),
            ContactSheet.frame(.twirl, at: 0.35),
            ContactSheet.frame(.twirl, at: 0.5),
            ContactSheet.frame(.twirl, at: 0.62),
        ]
        let cell: CGFloat = 186, scale: CGFloat = 2
        let w = Int(cell * scale) * frames.count, h = Int(cell * scale) * 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.91, blue: 0.88, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        let stage = ClawdLayerStage()
        for (i, f) in frames.enumerated() {
            let x = CGFloat(i) * cell
            // Top row: the whole-frame renderer, in a y-down space.
            ctx.saveGState()
            ctx.translateBy(x: x, y: cell * 2)
            ctx.scaleBy(x: 1, y: -1)
            ClawdRenderer(palette: .classic).draw(f, in: Ctx(cg: ctx), size: CGSize(width: cell, height: cell))
            ctx.restoreGState()
            // Bottom row: the layer tree, composited by Core Animation on the GPU like the screen.
            // (`CALayer.render(in:)` is a CPU approximation: it shows seams the screen doesn't have.)
            stage.update(f, palette: .classic, size: CGSize(width: cell, height: cell), backingScale: scale)
            stage.displayNow()
            if let gpu = GPUSnapshot.render(stage.root, size: CGSize(width: cell, height: cell), scale: scale),
               let image = gpu.image {
                ctx.draw(image, in: CGRect(x: x, y: 0, width: cell, height: cell))
            }
        }
        guard let image = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Times the per-frame work of the old whole-frame drawing against the layered stage, for a thinking
/// pose and for all 20 emotions.   Clawd --bench
enum StageBench {
    static func run() {
        let size = CGSize(width: 174, height: 174)   // Medium
        let director = AnimationDirector()
        let start = AnimationDirector.now
        director.setMode(.thinking(.activity(.claude, .editing), startedAt: start))
        let thinking = (0..<300).map { director.frame(at: start + 1 + Double($0) / 30) }
        var emotions: [RenderFrame] = []
        for e in Emotion.allCases {
            let n = Int(e.duration * 60)
            emotions += (0..<n).map { ContactSheet.frame(e, at: Double($0) / 60) }
        }
        for (name, frames) in [("thinking (editing, 30 fps)", thinking), ("all 20 emotions (60 fps)", emotions)] {
            let old = time(frames) { f in
                guard let ctx = CGContext(data: nil, width: 348, height: 348, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                ctx.scaleBy(x: 2, y: 2)
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
                ClawdRenderer(palette: .classic).draw(f, in: Ctx(cg: ctx), size: size)
            }
            let stage = ClawdLayerStage()
            stage.update(frames[0], palette: .classic, size: size, backingScale: 2)
            stage.displayNow()
            let new = time(frames) { f in
                stage.update(f, palette: .classic, size: size, backingScale: 2)
                stage.displayNow()
                CATransaction.flush()
            }
            print(String(format: "%@: whole frame %.2f ms, layered %.2f ms per frame (%d frames)", name, old, new, frames.count))
        }
    }

    private static func time(_ frames: [RenderFrame], _ body: (RenderFrame) -> Void) -> Double {
        let t0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for f in frames { autoreleasepool { body(f) } }
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t0) / 1e6 / Double(frames.count)
    }
}

/// Renders a layer tree the way the screen does, with Core Animation's GPU renderer, and reads it back.
enum GPUSnapshot {
    struct Result {
        let width: Int, height: Int
        let pixels: [UInt8]   // RGBA, premultiplied, top row first
        var image: CGImage? {
            guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    @MainActor
    static func render(_ layer: CALayer, size: CGSize, scale: CGFloat,
                       background: CGColor = CGColor(srgbRed: 0.93, green: 0.91, blue: 0.88, alpha: 1)) -> Result? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let w = Int(size.width * scale), h = Int(size.height * scale)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        let holder = CALayer()
        holder.frame = CGRect(x: 0, y: 0, width: w, height: h)
        holder.backgroundColor = background
        let scaler = CALayer()
        scaler.anchorPoint = .zero
        scaler.bounds = CGRect(origin: .zero, size: size)
        scaler.position = .zero
        scaler.transform = CATransform3DMakeScale(scale, scale, 1)
        holder.addSublayer(scaler)
        let parent = layer.superlayer
        scaler.addSublayer(layer)
        defer { layer.removeFromSuperlayer(); parent?.addSublayer(layer) }
        CATransaction.flush()
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace as String: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                kCARendererMetalCommandQueue as String: queue])
        renderer.layer = holder
        renderer.bounds = holder.frame
        CATransaction.flush()
        for _ in 0..<2 {
            renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
            renderer.addUpdate(renderer.bounds)
            renderer.render()
            renderer.endFrame()
        }
        // Wait for the GPU: a command buffer queued after the render's finishes after it.
        let done = queue.makeCommandBuffer()!
        done.commit()
        done.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        // BGRA → RGBA, and the texture's first row is the bottom of the layer tree.
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
        var flipped = [UInt8](repeating: 0, count: pixels.count)
        for y in 0..<h { flipped.replaceSubrange(y * w * 4..<(y + 1) * w * 4, with: pixels[(h - 1 - y) * w * 4..<(h - y) * w * 4]) }
        pixels = flipped
        return Result(width: w, height: h, pixels: pixels)
    }
}
