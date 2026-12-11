import AppKit
import SwiftUI
import Observation
import ClawdCore
import ClawdUsage

/// Wires the pieces together: behaviour → animation and bubble, clicks → usage, usage → reactions.
final class AppModel {
    let settings = AppSettings()
    let director = AnimationDirector()
    let brain: ClawdBrain
    let phrases: PhraseBank
    let activity = ActivityMonitor()
    let usage: UsageStore

    private(set) var panel: ClawdPanelController!
    private(set) var bubble: ThoughtBubbleController!
    private(set) var statusItem: StatusItemController!
    private var popover: UsagePopoverController!
    private var settingsWindow: SettingsWindowController?
    private var observers: [NSObjectProtocol] = []
    private var tasks: [Task<Void, Never>] = []
    private var playAllTask: Task<Void, Never>?

    init() {
        brain = ClawdBrain(settings: settings.behaviorSettings)
        phrases = PhraseBank(overrideURL: AppPaths.supportDirectory.appendingPathComponent("Phrases.json"))
        usage = UsageStore(settings: settings)
    }

    func start() {
        director.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel = ClawdPanelController(director: director, settings: settings)
        director.onChange = { [weak panel] in panel?.redraw() }
        bubble = ThoughtBubbleController(clawd: panel, director: director, settings: settings, phrases: phrases)
        bubble.usageHigh = { [weak self] in
            guard let self else { return false }
            return (self.usage.highestPlanPercent ?? 0) >= self.settings.warnThreshold * 100
        }
        statusItem = StatusItemController(model: self)
        popover = UsagePopoverController(rootView: UsagePanelView(store: usage, settings: settings, actions: usageActions))

        brain.onModeChange = { [weak self] old, new in self?.modeChanged(from: old, to: new) }
        brain.onRequest = { [weak self] source in
            guard let self, self.panel.isVisible else { return }
            self.bubble.noteRequest(source)
        }
        panel.onClick = { [weak self] in self?.clawdClicked() }
        panel.onDoubleClick = { [weak self] in self?.brain.send(.doubleClick) }
        panel.onDragBegan = { [weak self] in
            self?.popover.close()
            self?.brain.send(.dragBegan)
        }
        panel.onDragEnded = { [weak self] speed in self?.brain.send(.dragEnded(speed: speed)) }
        panel.onLongHover = { [weak self] in self?.brain.send(.longHover) }
        panel.onContextMenu = { [weak self] event in self?.showContextMenu(event) }
        panel.onMoved = { [weak self] in self?.bubble?.reposition() }

        activity.onChange = { [weak self] snapshot in self?.brain.activityChanged(snapshot) }
        // Debug: CLAWD_SIMULATE=off ignores real activity, for measuring true idle.
        let simulate = ProcessInfo.processInfo.environment["CLAWD_SIMULATE"]
        if simulate != "off", simulate != "emotions" { activity.start() }

        usage.onEvents = { [weak self] events in self?.react(to: events) }
        usage.start()

        observeSettings()
        observeSystem()
        if settings.showClawd { panel.show() }
        brain.send(.play(.wave))
        // Debug: CLAWD_SIMULATE=editing (or any category) pretends Claude Code is busy, for measuring;
        // CLAWD_SIMULATE=emotions plays all 20 in a row.
        if simulate == "emotions" {
            Task { try? await Task.sleep(for: .seconds(2.5)); playAllEmotions() }
        } else if let name = simulate, name != "off" {
            let category = ActivityCategory(rawValue: name) ?? .thinking
            Task { try? await Task.sleep(for: .seconds(2)); activity.simulate(.claude, category) }
        }
    }

    func stop() {
        activity.stop()
        usage.stop()
        brain.stop()
        tasks.forEach { $0.cancel() }
    }

    // MARK: - Behaviour → visuals

    private func modeChanged(from old: BehaviorMode, to new: BehaviorMode) {
        if ProcessInfo.processInfo.environment["CLAWD_LOG"] != nil {
            FileHandle.standardError.write(Data("mode: \(new)\n".utf8))
        }
        director.setMode(new)
        panel.updateBreathing(asleep: new.isSleeping)
        if let kind = new.thought, panel.isVisible {
            if old.isThinking { bubble.update(kind) } else { bubble.show(kind) }
        } else if old.isThinking {
            bubble.hide()
        }
    }

    // MARK: - Clicks and menus

    private func clawdClicked() {
        brain.send(.click)
        popover.toggle(relativeTo: panel.bodyRectInView, of: panel.interaction, preferredEdge: preferredEdge)
        if popover.isShown { usage.refresh(force: false) }
    }

    /// Open above Clawd when he sits low on the screen, below when he is high up.
    private var preferredEdge: NSRectEdge {
        let body = panel.bodyRectOnScreen
        let screen = (NSScreen.screens.first { $0.frame.contains(body.center) } ?? NSScreen.main)?.visibleFrame ?? .zero
        return body.midY < screen.midY ? .maxY : .minY
    }

    func showUsage(fromStatusItem: Bool) {
        if !fromStatusItem, panel.isVisible {
            popover.show(relativeTo: panel.bodyRectInView, of: panel.interaction, preferredEdge: preferredEdge)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        usage.refresh(force: false)
    }

    func refreshUsage(force: Bool) { usage.refresh(force: force) }

    func showSettings(_ tab: SettingsTab = .general) {
        popover.close()
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, store: usage) { [weak self] in self?.connectClaude() }
        }
        settingsWindow?.show(tab)
    }

    func showClawd() {
        settings.showClawd = true
    }

    private func connectClaude() {
        usage.connectClaudePlan()
    }

    private var usageActions: UsageActions {
        UsageActions(
            refresh: { [weak self] in self?.usage.refresh(force: true) },
            openSettings: { [weak self] tab in self?.showSettings(tab) },
            connectClaude: { [weak self] in self?.connectClaude() },
            goLiveCodex: { [weak self] in self?.showSettings(.sources) },
            retry: { [weak self] id in self?.usage.refresh(id) })
    }

    private func showContextMenu(_ event: NSEvent) {
        let menu = NSMenu()
        MenuBuilder.populate(menu, model: self, fromStatusItem: false)
        NSMenu.popUpContextMenu(menu, with: event, for: panel.interaction)
    }

    func playAllEmotions() {
        playAllTask?.cancel()
        playAllTask = Task { [weak self] in
            for e in Emotion.allCases {
                guard let self, !Task.isCancelled else { return }
                self.brain.send(.play(e))
                try? await Task.sleep(for: .seconds(e.duration + 0.6))
            }
        }
    }

    // MARK: - Usage → reactions

    private func react(to events: [UsageEvent]) {
        guard settings.usageReactions else { return }
        for event in events {
            switch event {
            case let .crossedAbove(_, _, threshold):
                brain.send(.alert(threshold >= 100 ? .deflated : .worried))
            case .didReset:
                brain.send(.alert(.celebrate))
            case .spendSpike:
                brain.send(.alert(.grumpy))
            }
        }
    }

    private func usageChanged() {
        let high = usage.highestPlanPercent
        director.tired = (high ?? 0) >= 90
        if settings.menuBarPercent, let high {
            statusItem.setTitle("\(Int(high.rounded()))%")
        } else {
            statusItem.setTitle(nil)
        }
    }

    // MARK: - Observation

    private func watch<T: Equatable & Sendable>(_ value: @escaping @MainActor @Sendable () -> T,
                                                 _ action: @escaping @MainActor (T) -> Void) {
        tasks.append(Task {
            var first = true
            for await v in Observations(value) {
                if first { first = false; continue }
                action(v)
            }
        })
    }

    private func observeSettings() {
        let settings = self.settings
        let usage = self.usage
        watch({ settings.size }) { [weak self] _ in
            self?.panel.applySize()
            self?.bubble.reposition()
        }
        watch({ settings.palette }) { [weak self] _ in self?.panel.redraw() }
        watch({ settings.behaviorSettings }) { [weak self] value in self?.brain.updateSettings(value) }
        watch({ settings.showClawd }) { [weak self] show in
            guard let self else { return }
            if show { self.panel.show() } else { self.bubble.hide(); self.popover.close(); self.panel.hide() }
        }
        watch({ usage.highestPlanPercent }) { [weak self] _ in self?.usageChanged() }
        watch({ settings.menuBarPercent }) { [weak self] _ in self?.usageChanged() }
        usageChanged()
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.brain.catchUp()
                self?.usage.refresh(force: false)
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.screensChanged() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.director.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self?.panel.updateBreathing()
            }
        })
    }
}

extension NSRect {
    var center: NSPoint { NSPoint(x: midX, y: midY) }
}
