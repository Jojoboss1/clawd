import AppKit
import ClawdCore

/// Shown in debug builds, or when the menu is opened with Option held.
enum DebugMenu {
    static func make(model: AppModel) -> NSMenu {
        let menu = NSMenu()

        let sim = NSMenu()
        for category in ActivityCategory.allCases {
            sim.addItem(ActionMenuItem("Claude Code: \(category.rawValue)") { [weak model] in
                model?.activity.simulate(.claude, category)
            })
        }
        sim.addItem(ActionMenuItem("Codex: running") { [weak model] in model?.activity.simulate(.codex, .running) })
        sim.addItem(.separator())
        sim.addItem(ActionMenuItem("Stop simulating") { [weak model] in model?.activity.simulate(nil) })
        let simItem = NSMenuItem(title: "Simulate Activity", action: nil, keyEquivalent: "")
        simItem.submenu = sim
        menu.addItem(simItem)

        menu.addItem(ActionMenuItem("Play All Emotions") { [weak model] in model?.playAllEmotions() })

        let alerts = NSMenu()
        for e in [Emotion.worried, .deflated, .celebrate, .grumpy] {
            alerts.addItem(ActionMenuItem("Usage alert: \(e.displayName)") { [weak model] in model?.brain.send(.alert(e)) })
        }
        let alertItem = NSMenuItem(title: "Usage Reactions", action: nil, keyEquivalent: "")
        alertItem.submenu = alerts
        menu.addItem(alertItem)

        menu.addItem(ActionMenuItem("Toggle Tired Eyes") { [weak model] in
            guard let model else { return }
            model.director.tired.toggle()
        })
        menu.addItem(ActionMenuItem("Save Contact Sheet to Desktop") {
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop/Clawd emotions.png")
            ContactSheet.write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        })
        return menu
    }
}
