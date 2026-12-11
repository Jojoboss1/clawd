import Foundation
import Observation
import ClawdUsage

/// Stands in for the network until the user opts in to live Codex data, so the provider falls back to its logs.
struct OfflineHTTPClient: HTTPClient {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

/// One card's worth of state.
struct SourceState: Equatable {
    var snapshot: Snapshot?
    var error: UsageError?
    var updatedAt: Date?
    var loading = false
}

/// Fetches every usage source on its own schedule, caches results to disk, and reports threshold events.
@Observable
final class UsageStore {
    private(set) var states: [ProviderID: SourceState] = [:]

    @ObservationIgnored var onEvents: (([UsageEvent]) -> Void)?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let logIndex = ClaudeLogIndex(cacheURL: ClaudeLogIndex.defaultCacheURL)
    @ObservationIgnored private let pricing = PricingTable.load(overrideURL: AppPaths.supportDirectory.appendingPathComponent("Pricing.json"))
    @ObservationIgnored let claudeStatusLine = ClaudeStatusLine(supportDirectory: AppPaths.supportDirectory)
    @ObservationIgnored private let claudePlan = ClaudePlanProvider(statusLine: ClaudeStatusLine(supportDirectory: AppPaths.supportDirectory))
    /// Clawd's status line script is in Claude Code's settings.
    private(set) var claudePlanConnected = false
    @ObservationIgnored let keys = AdminKeyStore()
    @ObservationIgnored private var watcher: ThresholdWatcher
    @ObservationIgnored private var timers: [ProviderID: Task<Void, Never>] = [:]
    @ObservationIgnored private var inFlight: Set<ProviderID> = []

    init(settings: AppSettings) {
        self.settings = settings
        claudePlanConnected = claudeStatusLine.state() == .installed
        if let data = UserDefaults.standard.data(forKey: "usage.watcher"),
           let saved = try? JSONDecoder().decode(ThresholdWatcher.self, from: data) {
            watcher = saved
        } else {
            watcher = ThresholdWatcher()
        }
        loadCache()
    }

    // MARK: - Public

    func state(_ id: ProviderID) -> SourceState { states[id] ?? SourceState() }

    /// For snapshots and the debug menu.
    func inject(_ id: ProviderID, _ state: SourceState) { states[id] = state }

    func isEnabled(_ id: ProviderID) -> Bool {
        switch id {
        case .claudePlan: settings.claudePlanEnabled
        case .claudeCode: settings.claudeLocalEnabled
        case .codexPlan: settings.codexPlanEnabled
        case .codexLocal: settings.codexLocalEnabled
        case .anthropicAPI: settings.anthropicAPIEnabled
        case .openAIAPI: settings.openAIAPIEnabled
        }
    }

    var lastUpdated: Date? {
        ProviderID.allCases.filter(isEnabled).compactMap { states[$0]?.updatedAt }.max()
    }

    var isLoading: Bool { states.values.contains { $0.loading } }

    /// Highest "used" percentage across plan windows, for the menu bar and tired eyes.
    var highestPlanPercent: Double? {
        [ProviderID.claudePlan, .codexPlan].filter(isEnabled)
            .compactMap { states[$0]?.snapshot?.planLimits?.windows.map(\.usedPercent).max() }
            .max()
    }

    func start() {
        for id in ProviderID.allCases { schedule(id, after: 0.5 + Double(id.hashValue & 3) * 0.3) }
    }

    func stop() {
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
    }

    /// Refresh everything that is older than its "stale" age (or everything, when forced).
    func refresh(force: Bool) {
        for id in ProviderID.allCases where isEnabled(id) {
            let age = state(id).updatedAt.map { -$0.timeIntervalSinceNow } ?? .infinity
            if force || age > staleAge(id) { refresh(id) }
        }
    }

    func sourcesChanged() {
        for id in ProviderID.allCases {
            if isEnabled(id) {
                // Turned back on: its refresh chain was stopped, so start it again.
                if timers[id] == nil { refresh(id) }
            } else {
                timers[id]?.cancel()
                timers[id] = nil
            }
        }
    }

    /// From the "Connect" button: adds Clawd's status line script to Claude Code's settings.
    func connectClaudePlan() {
        do {
            try claudeStatusLine.install()
            claudePlanConnected = true
            refresh(.claudePlan)
        } catch {
            claudePlanConnected = claudeStatusLine.state() == .installed
            states[.claudePlan] = SourceState(error: .setupFailed(error.message))
        }
    }

    func disconnectClaudePlan() {
        try? claudeStatusLine.uninstall()
        claudePlanConnected = claudeStatusLine.state() == .installed
        states[.claudePlan] = SourceState(error: .notConfigured)
        saveCache()
    }

    func refresh(_ id: ProviderID) {
        guard isEnabled(id), !inFlight.contains(id) else { return }
        if id == .claudePlan {
            // The user may have edited Claude Code's settings since; the card follows what's really there.
            claudePlanConnected = claudeStatusLine.state() == .installed
        }
        inFlight.insert(id)
        var s = state(id)
        s.loading = true
        states[id] = s
        let provider = makeProvider(id)
        Task {
            let result: Result<Snapshot, UsageError>
            do { result = .success(try await provider.fetch()) }
            catch { result = .failure((error as? UsageError) ?? .network(error.localizedDescription)) }
            self.finish(id, result)
        }
    }

    // MARK: - Internals

    private func makeProvider(_ id: ProviderID) -> any UsageProvider {
        let anthropicBudget = settings.anthropicBudget
        let openAIBudget = settings.openAIBudget
        switch id {
        case .claudePlan: return claudePlan
        case .claudeCode: return ClaudeCodeCostProvider(index: logIndex, pricing: pricing)
        case .codexPlan:
            return settings.codexLiveEnabled ? CodexPlanProvider() : CodexPlanProvider(http: OfflineHTTPClient())
        case .codexLocal: return CodexLocalUsageProvider(pricing: pricing)
        case .anthropicAPI:
            return AnthropicSpendProvider(keys: keys) { anthropicBudget > 0 ? Decimal(anthropicBudget) : nil }
        case .openAIAPI:
            return OpenAISpendProvider(keys: keys) { openAIBudget > 0 ? Decimal(openAIBudget) : nil }
        }
    }

    private func finish(_ id: ProviderID, _ result: Result<Snapshot, UsageError>) {
        inFlight.remove(id)
        var s = state(id)
        s.loading = false
        switch result {
        case let .success(snapshot):
            let old = s.snapshot
            s.snapshot = snapshot
            s.error = nil
            s.updatedAt = Date()
            states[id] = s
            watcher.thresholds = [settings.warnThreshold * 100, 100]
            let events = watcher.process(id, old: old, new: snapshot, now: Date())
            if let data = try? JSONEncoder().encode(watcher) { UserDefaults.standard.set(data, forKey: "usage.watcher") }
            if !events.isEmpty { onEvents?(events) }
            saveCache()
        case let .failure(error):
            s.error = error
            // Keep showing the last good numbers when a refresh fails for a passing reason.
            if error.isSetupIssue { s.snapshot = nil }
            states[id] = s
        }
        schedule(id, after: interval(id, failed: { if case .failure = result { true } else { false } }()))
    }

    private func schedule(_ id: ProviderID, after delay: Double) {
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if self.isEnabled(id) { self.refresh(id) } else { self.schedule(id, after: 300) }
        }
    }

    private func interval(_ id: ProviderID, failed: Bool) -> Double {
        if failed {
            switch id {
            case .claudePlan: return 60
            case .anthropicAPI, .openAIAPI: return 1800
            default: return 600
            }
        }
        switch id {
        case .claudePlan: return 60  // a small local file that changes whenever Claude Code replies
        case .codexPlan: return 300
        case .claudeCode, .codexLocal: return 120
        case .anthropicAPI, .openAIAPI: return 1800
        }
    }

    private func staleAge(_ id: ProviderID) -> Double {
        switch id {
        case .claudePlan, .codexPlan: 60
        case .claudeCode, .codexLocal: 30
        case .anthropicAPI, .openAIAPI: 300
        }
    }

    // MARK: - Disk cache (numbers only, never keys or tokens)

    private struct CacheEntry: Codable { var snapshot: Snapshot; var updatedAt: Date }

    private var cacheURL: URL { AppPaths.cacheDirectory.appendingPathComponent("usage-cache.json") }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let entries = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else { return }
        for (key, entry) in entries {
            guard let id = ProviderID(rawValue: key) else { continue }
            if id == .claudePlan, !claudePlanConnected { continue }
            states[id] = SourceState(snapshot: entry.snapshot, updatedAt: entry.updatedAt)
        }
    }

    private func saveCache() {
        var entries: [String: CacheEntry] = [:]
        for (id, s) in states {
            if let snap = s.snapshot, let at = s.updatedAt { entries[id.rawValue] = CacheEntry(snapshot: snap, updatedAt: at) }
        }
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: cacheURL, options: .atomic) }
    }
}

enum AppPaths {
    static let supportDirectory: URL = {
        let url = URL.applicationSupportDirectory.appendingPathComponent("Clawd", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let cacheDirectory: URL = {
        let url = URL.cachesDirectory.appendingPathComponent("app.clawd.desktop", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}
