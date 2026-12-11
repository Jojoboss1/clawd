import AppKit
import SwiftUI
import ClawdCore

/// Runs a closure for a menu item (kept alive by the item's representedObject).
final class MenuClosureTarget: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}

/// A menu item that runs a closure.
func ActionMenuItem(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
                    handler: @escaping () -> Void) -> NSMenuItem {
    let target = MenuClosureTarget(handler)
    let item = NSMenuItem(title: title, action: #selector(MenuClosureTarget.run), keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.target = target
    item.representedObject = target
    return item
}

final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
        super.init()
        if let button = item.button {
            button.image = Self.icon
            button.imagePosition = .imageLeading
            button.toolTip = "Clawd"
            button.setAccessibilityLabel("Clawd")
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    var button: NSStatusBarButton? { item.button }

    func setTitle(_ title: String?) {
        item.button?.title = title.map { " \($0)" } ?? ""
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let model else { return }
        menu.removeAllItems()
        MenuBuilder.populate(menu, model: model, fromStatusItem: true)
    }

    /// Clawd's silhouette as a template image, eyes punched out.
    static let icon: NSImage = {
        let size = NSSize(width: 20, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let k: CGFloat = 0.27
            var t = CGAffineTransform(translationX: rect.midX, y: rect.midY - 0.5).scaledBy(x: k, y: k)
            let silhouette = ClawdGeometry.silhouette(.neutral).cgPath.copy(using: &t)!
            ctx.addPath(silhouette)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.setBlendMode(.clear)
            for c in [ClawdGeometry.eyeCenterL, ClawdGeometry.eyeCenterR] {
                let eye = CGRect(x: c.x - 3.4, y: c.y - 4.6, width: 6.8, height: 9.2)
                ctx.addPath(CGPath(roundedRect: eye, cornerWidth: 3, cornerHeight: 3, transform: &t))
            }
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// The one menu, used by the menu bar item and by right-clicking Clawd.
enum MenuBuilder {
    static func populate(_ menu: NSMenu, model: AppModel, fromStatusItem: Bool) {
        menu.addItem(ActionMenuItem("Usage…", key: "u") { [weak model] in model?.showUsage(fromStatusItem: fromStatusItem) })
        menu.addItem(ActionMenuItem("Refresh Usage", key: "r") { [weak model] in model?.refreshUsage(force: true) })
        menu.addItem(.separator())

        let visible = model.settings.showClawd
        menu.addItem(ActionMenuItem(visible ? "Hide Clawd" : "Show Clawd", key: "") { [weak model] in
            model?.settings.showClawd.toggle()
        })

        let play = NSMenu()
        for e in Emotion.allCases {
            play.addItem(ActionMenuItem("\(e.emoji)  \(e.displayName)") { [weak model] in model?.brain.send(.play(e)) })
        }
        let playItem = NSMenuItem(title: "Play", action: nil, keyEquivalent: "")
        playItem.submenu = play
        menu.addItem(playItem)
        menu.addItem(ActionMenuItem("Think Out Loud") { [weak model] in model?.brain.send(.forceMusing) })
        menu.addItem(ActionMenuItem("Take a Nap") { [weak model] in model?.brain.send(.forceSleep) })

        #if DEBUG
        let showDebug = true
        #else
        let showDebug = NSEvent.modifierFlags.contains(.option)
        #endif
        if showDebug {
            let debugItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
            debugItem.submenu = DebugMenu.make(model: model)
            menu.addItem(debugItem)
        }

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Settings…", key: ",") { [weak model] in model?.showSettings() })
        menu.addItem(ActionMenuItem("Quit Clawd", key: "q") { NSApp.terminate(nil) })
    }
}
