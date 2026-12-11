import AppKit
import SwiftUI
import ClawdCore
import ClawdUsage

/// Renders the main surfaces to PNGs (`Clawd --snapshots <dir>`), with sample data and with this Mac's local logs.
/// Local only: no network requests, no Keychain reads.
enum Snapshots {
    static func write(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ContactSheet.write(to: dir.appendingPathComponent("emotions.png"))
        ContactSheet.write(to: dir.appendingPathComponent("emotions-print.png"), palette: .print)
        ContactSheet.writeGallery(to: dir.appendingPathComponent("faces.png"))

        let defaults = UserDefaults(suiteName: "clawd.snapshots")!
        let settings = AppSettings(defaults: defaults)

        let sample = UsageStore(settings: settings)
        fillSample(sample)
        await renderAppKit(UsagePanelView(store: sample, settings: settings, actions: UsageActions(), scrolls: false),
                     "usage-sample.png", dir)
        await renderAppKit(UsagePanelView(store: sample, settings: settings, actions: UsageActions(), scrolls: false),
                     "usage-sample-dark.png", dir, dark: true)
        for tab in [SettingsTab.general, .sources] {
            let nav = SettingsNavigation()
            nav.tab = tab
            await renderAppKit(SettingsView(settings: settings, store: sample, navigation: nav, connectClaude: {}),
                         "settings-\(tab.rawValue).png", dir)
        }

        let empty = UsageStore(settings: settings)
        empty.inject(.claudePlan, SourceState(error: .notConfigured))
        empty.inject(.codexPlan, SourceState(error: .noData))
        empty.inject(.claudeCode, SourceState(loading: true))
        empty.inject(.anthropicAPI, SourceState(error: .notConfigured))
        empty.inject(.openAIAPI, SourceState(error: .organizationRequired))
        empty.inject(.codexLocal, SourceState(error: .notConfigured))
        await renderAppKit(UsagePanelView(store: empty, settings: settings, actions: UsageActions(), scrolls: false),
                     "usage-setup.png", dir)

        // This Mac's own logs (Claude Code cost estimate, Codex limits and tokens).
        let local = UsageStore(settings: settings)
        let pricing = PricingTable.load(overrideURL: nil)
        let index = ClaudeLogIndex(cacheURL: AppPaths.cacheDirectory.appendingPathComponent("snapshot-index.json"))
        let providers: [any UsageProvider] = [ClaudeCodeCostProvider(index: index, pricing: pricing),
                                              CodexPlanProvider(http: OfflineHTTPClient()),
                                              CodexLocalUsageProvider(pricing: pricing)]
        local.inject(.claudePlan, SourceState(error: .notConfigured))
        local.inject(.anthropicAPI, SourceState(error: .notConfigured))
        local.inject(.openAIAPI, SourceState(error: .notConfigured))
        for p in providers {
            do { local.inject(p.id, SourceState(snapshot: try await p.fetch(), updatedAt: Date())) }
            catch { local.inject(p.id, SourceState(error: (error as? UsageError) ?? .noData)) }
        }
        await renderAppKit(UsagePanelView(store: local, settings: settings, actions: UsageActions(), scrolls: false),
                     "usage-local.png", dir)

        // The thought bubble, above-right of an imaginary head, composited by Core Animation as on screen.
        let bubble = BubbleStage()
        bubble.setScale(2)
        bubble.apply(BubbleStage.Geometry(panelSize: CGSize(width: 250, height: 140), cloudRect: CGRect(x: 30, y: 14, width: 200, height: 66),
                                          tail: CGPoint(x: 22, y: 128)))
        bubble.setText("Reading the codebase like a bedtime story…", revealed: 30)
        bubble.setShown()
        if let shot = GPUSnapshot.render(bubble.root, size: CGSize(width: 250, height: 140), scale: 2,
                                         background: CGColor(srgbRed: 0x7C / 255.0, green: 0x93 / 255.0, blue: 0xB4 / 255.0, alpha: 1)),
           let image = shot.image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("bubble.png"))
            print("✔ bubble.png")
        } else {
            print("✘ bubble.png")
        }

        // Sizes and the menu bar icon.
        render(HStack(alignment: .bottom, spacing: 8) {
            ForEach(ClawdSize.allCases) { size in
                ClawdStillView(frame: RenderFrame()).frame(width: 124 * size.scale, height: 124 * size.scale)
            }
        }.padding().background(Color(hex: 0x2B3440)), "sizes.png", dir)
        render(Image(nsImage: StatusItemController.icon).resizable().frame(width: 80, height: 64).padding()
            .background(.white), "menubar-icon.png", dir)
    }

    /// Clawd alone on a transparent 1024 px canvas, centred, for the Icon Composer layer.
    static func writeIconArt(to url: URL) {
        var pose = Pose()
        pose[.mouthOpacity] = 1
        pose[.mouthSmile] = 0.75
        pose[.mouthWidth] = 1
        pose[.blush] = 0.55
        let frame = RenderFrame(pose: pose, eyeStyle: .normal, eyeAmount: 0)
        // The stage centre sits 28 units above Clawd's centre, so shift him up and zoom a little.
        let zoom = 1.1
        let shift = -(28.0 / 124.0) * 1024 * zoom
        let view = ClawdStillView(frame: frame, palette: .classic)
            .frame(width: 1024, height: 1024)
            .scaleEffect(zoom)
            .offset(y: shift)
            .frame(width: 1024, height: 1024)
            .clipped()
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        renderer.isOpaque = false
        guard let cg = renderer.cgImage else { print("✘ icon art"); return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("✔ \(url.lastPathComponent) \(cg.width)×\(cg.height)")
    }

    private static func fillSample(_ store: UsageStore) {
        let now = Date()
        let cal = Calendar.current
        func days(_ f: (Int) -> Double) -> [DailyAmount] {
            (0..<30).map { i in
                let day = cal.startOfDay(for: cal.date(byAdding: .day, value: i - 29, to: now)!)
                return DailyAmount(day: day, amount: Decimal(f(i)), tokens: Int(f(i) * 90_000))
            }
        }
        store.inject(.claudePlan, SourceState(snapshot: .plan(PlanLimits(
            windows: [
                LimitWindow(id: "five_hour", label: "5-hour", usedPercent: 37, resetsAt: now.addingTimeInterval(8040)),
                LimitWindow(id: "seven_day", label: "Weekly", usedPercent: 64, resetsAt: now.addingTimeInterval(3 * 86400 + 7200))],
            source: .claudeCode(asOf: now.addingTimeInterval(-300)))), updatedAt: now.addingTimeInterval(-120)))
        store.inject(.codexPlan, SourceState(snapshot: .plan(PlanLimits(
            planName: "Plus", windows: [
                LimitWindow(id: "codex_300m", label: "5-hour", usedPercent: 12, resetsAt: now.addingTimeInterval(4000)),
                LimitWindow(id: "codex_10080m", label: "Weekly", usedPercent: 93, resetsAt: now.addingTimeInterval(2 * 86400))],
            credits: Credits(hasCredits: true, unlimited: false, balance: "120"),
            source: .logSnapshot(asOf: now.addingTimeInterval(-840)),
            note: "ChatGPT chat message caps aren't available via any API.")), updatedAt: now))
        store.inject(.claudeCode, SourceState(snapshot: .spend(SpendReport(
            today: 4.12, last7Days: 31.2, monthToDate: 88.4, tokensToday: 2_100_000, tokensMonth: 61_000_000,
            daily: days { i in 1.5 + 3 * abs(sin(Double(i) * 0.7)) }, byModel: [
                ModelAmount(model: "claude-opus-4-7", amount: 60.1, tokens: 30_000_000),
                ModelAmount(model: "claude-sonnet-4-6", amount: 24.3, tokens: 25_000_000),
                ModelAmount(model: "claude-haiku-4-5", amount: 4, tokens: 6_000_000)],
            isEstimate: true)), updatedAt: now))
        store.inject(.anthropicAPI, SourceState(snapshot: .spend(SpendReport(
            today: 1.2, last7Days: 9.8, monthToDate: 38.4, daily: days { i in i % 6 == 0 ? 0 : 1 + Double(i % 4) },
            byModel: [ModelAmount(model: "claude-sonnet-4-6", amount: 30, tokens: 0), ModelAmount(model: "Other", amount: 8.4, tokens: 0)],
            budget: 100, isEstimate: false, usesUTCDays: true)), updatedAt: now.addingTimeInterval(-600)))
        store.inject(.openAIAPI, SourceState(error: .notConfigured))
        store.inject(.codexLocal, SourceState(snapshot: .spend(SpendReport(
            tokensToday: 840_000, tokensMonth: 12_300_000, daily: days { i in Double((i * 7) % 5) },
            byModel: [ModelAmount(model: "gpt-5.5-codex", amount: 0, tokens: 12_000_000)],
            isEstimate: true, unpricedModels: ["gpt-5.5-codex"])), updatedAt: now))
    }

    /// Real AppKit rendering (buttons, charts, materials) through an off-screen window at the screen's scale.
    /// Waits a moment so onAppear state lands; animations are switched off so rings show their final value.
    private static func renderAppKit<V: View>(_ view: V, _ name: String, _ dir: URL, dark: Bool = false) async {
        let root = view
            .background(Color(nsColor: .windowBackgroundColor))
            .transaction { $0.animation = nil }
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        host.display()
        defer { window.orderOut(nil); window.contentView = nil }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("✘ \(name)"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent(name))
            print("✔ \(name) \(Int(size.width))×\(Int(size.height))")
        }
    }

    private static func render<V: View>(_ view: V, _ name: String, _ dir: URL) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
            print("✘ \(name)")
            return
        }
        try? png.write(to: dir.appendingPathComponent(name))
        print("✔ \(name)")
    }
}
