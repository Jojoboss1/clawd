import AppKit
import SwiftUI
import ClawdCore

/// Renders every emotion at several moments into one image, to check the faces at a glance.
enum ContactSheet {
    static let samples = 6

    static func write(to url: URL, palette: ClawdPalette = .classic) {
        let view = Sheet(palette: palette)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("Could not render the contact sheet\n".utf8))
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url)
    }

    static func frame(_ e: Emotion, at t: Double) -> RenderFrame {
        let clip = EmotionCatalog.clip(for: e)
        let eyes = clip.eyes(at: t)
        return RenderFrame(pose: clip.pose(at: t), eyeStyle: eyes.style, eyeAmount: eyes.amount,
                           props: clip.props(at: t), time: t)
    }

    private struct Sheet: View {
        let palette: ClawdPalette
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text("Neutral").font(.system(size: 11, weight: .semibold, design: .rounded)).frame(width: 90, alignment: .leading)
                    ClawdStillView(frame: RenderFrame(), palette: palette).frame(width: 120, height: 120)
                    ClawdStillView(frame: RenderFrame(pose: blinkPose), palette: palette).frame(width: 120, height: 120)
                    ClawdStillView(frame: RenderFrame(eyeStyle: .closed, eyeAmount: 1), palette: palette).frame(width: 120, height: 120)
                }
                ForEach(Emotion.allCases, id: \.self) { e in
                    HStack(spacing: 0) {
                        Text("\(e.emoji) \(e.displayName)\n\(String(format: "%.1f s", e.duration))")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .frame(width: 90, alignment: .leading)
                        ForEach(0..<ContactSheet.samples, id: \.self) { i in
                            let t = e.duration * (Double(i) + 0.5) / Double(ContactSheet.samples)
                            ClawdStillView(frame: ContactSheet.frame(e, at: t), palette: palette)
                                .frame(width: 120, height: 120)
                                .overlay(alignment: .bottomTrailing) {
                                    Text(String(format: "%.2f", t)).font(.system(size: 8)).foregroundStyle(.secondary).padding(2)
                                }
                        }
                    }
                }
            }
            .padding(10)
            .background(Color(hex: 0xEDE7E1))
        }

        private var blinkPose: Pose {
            var p = Pose()
            p[.lidL] = 0.55; p[.lidR] = 0.55
            p[.gazeX] = 1.8; p[.gazeY] = 1
            return p
        }
    }
}
