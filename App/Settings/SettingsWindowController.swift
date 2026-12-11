import AppKit
import SwiftUI

final class SettingsWindowController {
    private let window: NSWindow
    let navigation = SettingsNavigation()

    init(settings: AppSettings, store: UsageStore, connectClaude: @escaping () -> Void) {
        let root = SettingsView(settings: settings, store: store, navigation: navigation, connectClaude: connectClaude)
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: hosting)
        window.title = "Clawd Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("ClawdSettings")
    }

    func show(_ tab: SettingsTab) {
        navigation.tab = tab
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
