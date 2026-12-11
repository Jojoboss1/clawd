import Foundation
import ClawdCore

/// Watches Claude Code and Codex session logs with FSEvents and reports when either is busy.
/// Only the tail of a changed file is read, and only message types, stop reasons and tool names.
final class ActivityMonitor {
    var onChange: ((ActivitySnapshot) -> Void)?

    private let tracker = ActivityTracker()
    private var stream: FileEventStream?
    private var last = ActivitySnapshot()
    private var expiryTask: Task<Void, Never>?
    private(set) var simulated = false

    func start() {
        Task { [self] in   // the monitor lives as long as the app
            await tracker.primeRecent()
            let paths = await tracker.watchPaths
            let stream = FileEventStream(paths: paths, latency: 0.4) { [weak self] changed in
                Task { @MainActor in self?.ingest(changed) }
            }
            stream.start()
            self.stream = stream
            await refresh()
        }
    }

    func stop() {
        stream?.stop()
        expiryTask?.cancel()
    }

    private func ingest(_ paths: [String]) {
        guard !simulated else { return }
        Task {
            await tracker.ingest(paths: paths)
            await refresh()
        }
    }

    private func refresh() async {
        guard !simulated else { return }
        let snapshot = await tracker.snapshot()
        publish(snapshot)
        expiryTask?.cancel()
        if let expiry = await tracker.nextExpiry() {
            let delay = max(0.5, expiry.timeIntervalSinceNow + 0.2)
            expiryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    private func publish(_ snapshot: ActivitySnapshot) {
        guard snapshot != last else { return }
        last = snapshot
        onChange?(snapshot)
    }

    // MARK: - Debug

    func simulate(_ source: ActivitySource?, _ category: ActivityCategory = .thinking) {
        if let source {
            simulated = true
            var s = ActivitySnapshot()
            // Simulated work starts like real work: with a message you just sent.
            let busy = SourceActivity(busy: true, category: category, lastEvent: Date(), lastPrompt: last[source].lastPrompt ?? Date())
            if source == .claude { s.claude = busy } else { s.codex = busy }
            publish(s)
        } else {
            publish(ActivitySnapshot())
            simulated = false
            Task { await refresh() }
        }
    }
}
