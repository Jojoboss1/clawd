import Foundation

public struct SourceActivity: Sendable, Equatable {
    public var busy: Bool
    public var category: ActivityCategory
    public var lastEvent: Date?
    /// When you last sent this app a request (newest across its sessions).
    public var lastPrompt: Date?

    public init(busy: Bool = false, category: ActivityCategory = .thinking, lastEvent: Date? = nil, lastPrompt: Date? = nil) {
        self.busy = busy
        self.category = category
        self.lastEvent = lastEvent
        self.lastPrompt = lastPrompt
    }
}

public struct ActivitySnapshot: Sendable, Equatable {
    public var claude = SourceActivity()
    public var codex = SourceActivity()

    public init(claude: SourceActivity = .init(), codex: SourceActivity = .init()) {
        self.claude = claude
        self.codex = codex
    }

    public var anyBusy: Bool { claude.busy || codex.busy }

    public subscript(source: ActivitySource) -> SourceActivity {
        source == .claude ? claude : codex
    }

    /// Sources you sent a request to since `old`, as long as the request is under `maxAge` old
    /// (so logs read at launch don't count as new).
    public func newRequests(since old: ActivitySnapshot, now: Date = Date(), maxAge: TimeInterval = 30) -> [ActivitySource] {
        ActivitySource.allCases.filter { source in
            guard let prompt = self[source].lastPrompt, now.timeIntervalSince(prompt) < maxAge else { return false }
            return old[source].lastPrompt.map { prompt > $0 } ?? true
        }
    }

    /// The busy source with the most recent event (Claude wins ties).
    public var primary: (source: ActivitySource, category: ActivityCategory)? {
        switch (claude.busy, codex.busy) {
        case (true, false): return (.claude, claude.category)
        case (false, true): return (.codex, codex.category)
        case (true, true):
            let c = claude.lastEvent ?? .distantPast, x = codex.lastEvent ?? .distantPast
            return x > c ? (.codex, codex.category) : (.claude, claude.category)
        default: return nil
        }
    }
}

/// Tracks whether Claude Code / Codex sessions are mid-turn, from the tails of their logs.
public actor ActivityTracker {
    struct FileState {
        var source: ActivitySource
        var tail: TailState
        var observedAt: Date
        /// Kept across reads: later entries in the turn no longer show the prompt.
        var lastPromptAt: Date?
    }

    private var files: [String: FileState] = [:]
    public let claudeRoots: [URL]
    public let codexRoots: [URL]

    public static let defaultClaudeRoots: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appending(path: ".claude/projects"), home.appending(path: ".config/claude/projects")]
    }()

    public static let defaultCodexRoots: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appending(path: ".codex/sessions")]
    }()

    public init(claudeRoots: [URL] = ActivityTracker.defaultClaudeRoots, codexRoots: [URL] = ActivityTracker.defaultCodexRoots) {
        self.claudeRoots = claudeRoots
        self.codexRoots = codexRoots
    }

    public var watchPaths: [String] { (claudeRoots + codexRoots).map(\.path) }

    /// How long a session may stay silent and still count as busy.
    static func timeout(for phase: TailState.Phase, source: ActivitySource) -> TimeInterval {
        if source == .codex { return 600 }
        switch phase {
        case .toolRunning: return 600
        case .waitingOnModel: return 300
        case .working: return 180
        case .finished: return 0
        }
    }

    func source(for path: String) -> ActivitySource? {
        guard path.hasSuffix(".jsonl") else { return nil }
        if claudeRoots.contains(where: { path.hasPrefix($0.path) }) { return .claude }
        if codexRoots.contains(where: { path.hasPrefix($0.path) }) { return .codex }
        return nil
    }

    /// Re-reads the tails of changed files.
    public func ingest(paths: [String], now: Date = Date()) {
        for path in Set(paths) {
            guard let source = source(for: path) else { continue }
            let url = URL(fileURLWithPath: path)
            let tail = source == .claude ? LogTail.claudeState(url: url) : LogTail.codexState(url: url)
            if let tail {
                let previous = files[path]?.lastPromptAt
                let prompt = [previous, tail.promptAt].compactMap { $0 }.max()
                files[path] = FileState(source: source, tail: tail, observedAt: now, lastPromptAt: prompt)
            }
        }
        prune(now: now)
    }

    /// On launch: look at logs touched in the last few minutes so an already-running session is noticed.
    public func primeRecent(now: Date = Date(), within: TimeInterval = 600) {
        var recent: [String] = []
        let fm = FileManager.default
        for root in claudeRoots + codexRoots where fm.fileExists(atPath: root.path) {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                        options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in e where url.pathExtension == "jsonl" {
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let mod, now.timeIntervalSince(mod) < within { recent.append(url.path) }
            }
        }
        ingest(paths: recent, now: now)
    }

    private func isBusy(_ f: FileState, now: Date) -> Bool {
        guard f.tail.isWorking else { return false }
        let last = f.tail.timestamp ?? f.observedAt
        return now.timeIntervalSince(last) < Self.timeout(for: f.tail.phase, source: f.source)
    }

    private func prune(now: Date) {
        files = files.filter { now.timeIntervalSince($0.value.observedAt) < 3600 }
    }

    public func snapshot(now: Date = Date()) -> ActivitySnapshot {
        var snap = ActivitySnapshot()
        for source in ActivitySource.allCases {
            let busyFiles = files.values.filter { $0.source == source && isBusy($0, now: now) }
            let newest = busyFiles.max { ($0.tail.timestamp ?? $0.observedAt) < ($1.tail.timestamp ?? $1.observedAt) }
            let lastPrompt = files.values.filter { $0.source == source }.compactMap(\.lastPromptAt).max()
            let state = SourceActivity(busy: newest != nil, category: newest?.tail.category ?? .thinking,
                                       lastEvent: newest.map { $0.tail.timestamp ?? $0.observedAt }, lastPrompt: lastPrompt)
            if source == .claude { snap.claude = state } else { snap.codex = state }
        }
        return snap
    }

    /// The next moment a busy session would time out (so the app can re-check then).
    public func nextExpiry(now: Date = Date()) -> Date? {
        files.values.filter { isBusy($0, now: now) }.map {
            let last = $0.tail.timestamp ?? $0.observedAt
            return last.addingTimeInterval(Self.timeout(for: $0.tail.phase, source: $0.source))
        }.min()
    }
}
