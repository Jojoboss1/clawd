import AppKit
import SwiftUI

/// The usage breakdown in an NSPopover, anchored to Clawd or to the menu bar item.
final class UsagePopoverController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let hosting: NSHostingController<UsagePanelView>

    init(rootView: UsagePanelView) {
        hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = .preferredContentSize
        super.init()
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    var isShown: Bool { popover.isShown }

    func toggle(relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        if popover.isShown { close() } else { show(relativeTo: rect, of: view, preferredEdge: preferredEdge) }
    }

    func show(relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        NSApp.activate()
        popover.show(relativeTo: rect, of: view, preferredEdge: preferredEdge)
    }

    func close() {
        if popover.isShown { popover.performClose(nil) }
    }
}
