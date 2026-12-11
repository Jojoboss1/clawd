import Foundation
import Synchronization

/// Incremental index of Claude Code's JSONL logs (`~/.claude/projects/**/*.jsonl`, recursive,
/// including `subagents/`). Keeps one compact record per API response for the last 62 days,
/// deduplicated GLOBALLY by `message.id + requestId`, and persists records + per-file byte
/// offsets to `cacheURL` so later refreshes only read appended bytes.
///
/// Scanning runs on background threads (parallel per file); the actor stays responsive and
/// `progress` reports 0...1 while a scan is running.
public actor ClaudeLogIndex {
    /// `~/.claude/projects` and `~/.config/claude/projects` (plus `$CLAUDE_CONFIG_DIR/projects`), existing ones only.
    public static var defaultRoots: [URL] {
        let home = URL.homeDirectory
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            for part in env.split(separator: ",") where !part.trimmingCharacters(in: .whitespaces).isEmpty {
                candidates.append(URL(fileURLWithPath: String(part).trimmingCharacters(in: .whitespaces), isDirectory: true)
                    .appending(path: "projects", directoryHint: .isDirectory))
            }
        }
        candidates.append(home.appending(path: ".claude/projects", directoryHint: .isDirectory))
        candidates.append(home.appending(path: ".config/claude/projects", directoryHint: .isDirectory))
        var seen = Set<String>()
        return candidates.filter { url in
            var isDir: ObjCBool = false
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return false }
            return seen.insert(path).inserted
        }
    }

    /// Suggested cache location: `~/Library/Caches/app.clawd.desktop/claude-log-index.json`.
    public static var defaultCacheURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL.homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory)
        return caches
            .appending(path: "app.clawd.desktop", directoryHint: .isDirectory)
            .appending(path: "claude-log-index.json", directoryHint: .notDirectory)
    }

    static let retentionDays = 62
    static let cacheVersion = 1

    public nonisolated let roots: [URL]
    public nonisolated let cacheURL: URL

    private var files: [String: FileState] = [:]
    private var records: [String: UsageRecord] = [:]
    private var lastRefresh: Date?
    private var cacheLoaded = false
    private var scanning = false
    private var scanTotalBytes: Int64 = 0
    private let bytesDone = ByteCounter()
    private var inFlight: Task<Void, Never>?
    private var lastScanStats = ScanStats()

    public init(roots: [URL] = ClaudeLogIndex.defaultRoots, cacheURL: URL) {
        self.roots = roots
        self.cacheURL = cacheURL
    }

    /// 0...1 while a scan is running, nil otherwise.
    public var progress: Double? {
        guard scanning else { return nil }
        guard scanTotalBytes > 0 else { return 0 }
        return min(1, Double(bytesDone.value) / Double(scanTotalBytes))
    }

    /// When the last refresh finished.
    public var lastRefreshDate: Date? { lastRefresh }
    /// Number of distinct (deduplicated) API responses currently indexed.
    public var recordCount: Int { records.count }
    /// Distinct model ids currently indexed.
    public var modelIDs: [String] { Set(records.values.map(\.model)).sorted() }
    /// Statistics about the most recent refresh.
    public var lastScan: ScanStats { lastScanStats }

    public struct ScanStats: Sendable, Equatable {
        public var filesSeen = 0
        public var filesRead = 0
        public var bytesRead: Int64 = 0
        public var linesDecoded = 0
        public var duration: TimeInterval = 0
    }

    /// Incremental refresh; the first call loads the cache (if any) and scans everything new.
    /// Concurrent calls share one scan.
    public func refresh() async {
        await refresh(now: Date())
    }

    public func refresh(now: Date) async {
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { await self.performRefresh(now: now) }
        inFlight = task
        await task.value
        inFlight = nil
    }

    /// Aggregates by `calendar` days (local calendar for Claude Code). Always an estimate.
    public func report(pricing: PricingTable, now: Date = Date(), calendar: Calendar = .current) -> SpendReport {
        let todayStart = calendar.startOfDay(for: now)
        let windowStart = calendar.date(byAdding: .day, value: -(SpendAggregator.dailyWindow + 1), to: todayStart) ?? todayStart
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? todayStart
        let earliest = min(windowStart, monthStart).timeIntervalSince1970
        var entryCache: [String: PricingTable.Entry?] = [:]
        var entries: [SpendEntry] = []
        entries.reserveCapacity(records.count)
        for r in records.values where r.time >= earliest {
            let entry: PricingTable.Entry?
            if let cached = entryCache[r.model] {
                entry = cached
            } else {
                entry = pricing.entry(for: r.model)
                entryCache[r.model] = entry
            }
            let usage = r.usage
            entries.append(SpendEntry(
                date: Date(timeIntervalSince1970: r.time),
                model: r.model,
                amount: entry.map { CostCalculator.cost(usage: usage, entry: $0) },
                tokens: usage.totalTokens
            ))
        }
        return SpendAggregator.makeReport(
            entries: entries, now: now, calendar: calendar,
            isEstimate: true, usesUTCDays: false, budget: nil, dataAsOf: lastRefresh
        )
    }

    // MARK: - Refresh

    private func performRefresh(now: Date) async {
        let started = Date()
        if !cacheLoaded {
            loadCache()
            cacheLoaded = true
        }
        let cutoff = now.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
        let discovered = await Self.discoverFiles(roots: roots)

        var nextFiles: [String: FileState] = [:]
        var jobs: [ScanJob] = []
        for file in discovered {
            let previous = files[file.path]
            if let previous, previous.inode == file.info.inode, file.info.size >= previous.offset {
                if file.info.size == previous.offset {
                    nextFiles[file.path] = previous
                } else {
                    jobs.append(ScanJob(path: file.path, start: previous.offset, info: file.info))
                }
            } else if previous == nil, file.info.modified < cutoff {
                // Untouched for longer than the retention window: nothing in it can be recent.
                nextFiles[file.path] = FileState(inode: file.info.inode, size: file.info.size, offset: file.info.size)
            } else {
                // New, truncated or replaced (inode changed): rescan from the start.
                jobs.append(ScanJob(path: file.path, start: 0, info: file.info))
            }
        }
        jobs.sort { ($0.info.size - $0.start) > ($1.info.size - $1.start) }

        scanTotalBytes = jobs.reduce(0) { $0 + Int64($1.info.size - $1.start) }
        bytesDone.reset()
        scanning = true
        let results = await Self.runJobs(jobs, cutoff: cutoff.timeIntervalSince1970, counter: bytesDone)
        scanning = false

        var stats = ScanStats(filesSeen: discovered.count, filesRead: jobs.count)
        for result in results {
            stats.bytesRead += result.bytesRead
            stats.linesDecoded += result.linesDecoded
            guard let newOffset = result.newOffset else {
                if let previous = files[result.path] { nextFiles[result.path] = previous }
                continue
            }
            nextFiles[result.path] = FileState(inode: result.info.inode, size: result.info.size, offset: newOffset)
            for (key, record) in result.records {
                if let existing = records[key] {
                    records[key] = existing.merged(with: record)
                } else {
                    records[key] = record
                }
            }
        }
        let filesChanged = nextFiles != files
        files = nextFiles
        let cutoffTime = cutoff.timeIntervalSince1970
        let countBefore = records.count
        records = records.filter { $0.value.time >= cutoffTime }
        lastRefresh = now
        stats.duration = Date().timeIntervalSince(started)
        lastScanStats = stats
        // Rewrite the cache only when something changed (or it doesn't exist yet).
        if filesChanged || !jobs.isEmpty || records.count != countBefore
            || !FileManager.default.fileExists(atPath: cacheURL.path) {
            saveCache()
        }
    }

    struct DiscoveredFile: Sendable {
        var path: String
        var info: JSONLTail.FileInfo
    }

    @concurrent
    static func discoverFiles(roots: [URL]) async -> [DiscoveredFile] {
        discoverFilesSync(roots: roots)
    }

    static func discoverFilesSync(roots: [URL]) -> [DiscoveredFile] {
        var result: [DiscoveredFile] = []
        var seen = Set<String>()
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted, let info = JSONLTail.info(path) else { continue }
                result.append(DiscoveredFile(path: path, info: info))
            }
        }
        return result
    }

    @concurrent
    static func runJobs(_ jobs: [ScanJob], cutoff: Double, counter: ByteCounter) async -> [ScanResult] {
        guard !jobs.isEmpty else { return [] }
        let width = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 8))
        return await withTaskGroup(of: ScanResult.self, returning: [ScanResult].self) { group in
            var results: [ScanResult] = []
            results.reserveCapacity(jobs.count)
            var nextIndex = 0
            while nextIndex < min(width, jobs.count) {
                let job = jobs[nextIndex]
                nextIndex += 1
                group.addTask { scanFile(job, cutoff: cutoff, counter: counter) }
            }
            while let result = await group.next() {
                results.append(result)
                if nextIndex < jobs.count {
                    let job = jobs[nextIndex]
                    nextIndex += 1
                    group.addTask { scanFile(job, cutoff: cutoff, counter: counter) }
                }
            }
            return results
        }
    }

    private static let assistantNeedle = Array(#""assistant""#.utf8)
    private static let usageNeedle = Array(#""usage""#.utf8)

    static func scanFile(_ job: ScanJob, cutoff: Double, counter: ByteCounter) -> ScanResult {
        var result = ScanResult(path: job.path, info: job.info)
        let decoder = JSONDecoder()
        var local: [String: UsageRecord] = [:]
        var bytesRead: Int64 = 0
        var linesDecoded = 0
        do {
            let offset = try JSONLTail.forEachLine(
                in: URL(fileURLWithPath: job.path),
                from: job.start,
                onBytesRead: { n in
                    counter.add(n)
                    bytesRead += Int64(n)
                },
                onLine: { line in
                    guard JSONLTail.contains(line, assistantNeedle), JSONLTail.contains(line, usageNeedle) else { return }
                    linesDecoded += 1
                    guard let (key, record) = parseLine(line, decoder: decoder), record.time >= cutoff else { return }
                    if let existing = local[key] {
                        local[key] = existing.merged(with: record)
                    } else {
                        local[key] = record
                    }
                }
            )
            result.newOffset = offset
            result.records = local
        } catch {
            result.newOffset = nil
        }
        result.bytesRead = bytesRead
        result.linesDecoded = linesDecoded
        return result
    }

    /// Parses one log line into (dedupe key, record). Returns nil for non-assistant lines,
    /// lines without usage, and `<synthetic>` messages.
    static func parseLine(_ line: UnsafeRawBufferPointer, decoder: JSONDecoder) -> (String, UsageRecord)? {
        guard let base = line.baseAddress else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let dto = try? decoder.decode(ClaudeLogLine.self, from: data),
              dto.type == "assistant",
              let message = dto.message,
              let usage = message.usage,
              let model = message.model, !model.isEmpty, model != "<synthetic>",
              let timestamp = dto.timestamp, let date = ISODates.parse(timestamp)
        else { return nil }

        let key: String
        if let id = message.id, let requestId = dto.requestId {
            key = "\(id)|\(requestId)"
        } else if let id = message.id {
            key = "\(dto.sessionId ?? "")|\(id)"
        } else if let uuid = dto.uuid {
            key = "uuid|\(uuid)"
        } else {
            return nil
        }

        let cacheCreation = usage.cache_creation_input_tokens ?? 0
        var write5m = cacheCreation
        var write1h = 0
        if let breakdown = usage.cache_creation,
           breakdown.ephemeral_5m_input_tokens != nil || breakdown.ephemeral_1h_input_tokens != nil {
            write5m = breakdown.ephemeral_5m_input_tokens ?? 0
            write1h = breakdown.ephemeral_1h_input_tokens ?? 0
            // Any creation tokens not covered by the breakdown are billed as 5-minute writes.
            let rest = cacheCreation - write5m - write1h
            if rest > 0 { write5m += rest }
        }
        let tokens = TokenUsage(
            inputTokens: usage.input_tokens ?? 0,
            outputTokens: usage.output_tokens ?? 0,
            cacheWrite5mTokens: write5m,
            cacheWrite1hTokens: write1h,
            cacheReadTokens: usage.cache_read_input_tokens ?? 0,
            webSearchRequests: usage.server_tool_use?.web_search_requests ?? 0,
            isFast: usage.speed?.lowercased() == "fast",
            isUSInference: usage.inference_geo?.lowercased() == "us"
        )
        return (key, UsageRecord(time: date.timeIntervalSince1970, model: model, usage: tokens))
    }

    // MARK: - Cache

    private struct CacheFile: Codable {
        var version: Int
        var roots: [String]
        var lastRefresh: Date?
        var files: [String: FileState]
        var records: [String: UsageRecord]
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(CacheFile.self, from: data),
              cache.version == Self.cacheVersion,
              cache.roots == roots.map(\.standardizedFileURL.path)
        else { return }
        files = cache.files
        records = cache.records
        lastRefresh = cache.lastRefresh
    }

    private func saveCache() {
        let cache = CacheFile(
            version: Self.cacheVersion,
            roots: roots.map(\.standardizedFileURL.path),
            lastRefresh: lastRefresh,
            files: files,
            records: records
        )
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: [.atomic])
    }
}

// MARK: - Supporting types

struct FileState: Codable, Sendable, Equatable {
    var inode: UInt64
    var size: UInt64
    /// Byte offset just past the last consumed newline.
    var offset: UInt64
}

struct ScanJob: Sendable {
    var path: String
    var start: UInt64
    var info: JSONLTail.FileInfo
}

struct ScanResult: Sendable {
    var path: String
    var info: JSONLTail.FileInfo
    /// nil when the file could not be read (previous state is kept).
    var newOffset: UInt64?
    var records: [String: UsageRecord] = [:]
    var bytesRead: Int64 = 0
    var linesDecoded = 0

    init(path: String, info: JSONLTail.FileInfo) {
        self.path = path
        self.info = info
    }
}

/// Compact per-response record (short JSON keys keep the cache small).
struct UsageRecord: Codable, Sendable, Equatable {
    var time: Double
    var model: String
    var usage: TokenUsage

    private enum CodingKeys: String, CodingKey { case t, m, i, o, w5, w1, r, s, f, u }

    init(time: Double, model: String, usage: TokenUsage) {
        self.time = time
        self.model = model
        self.usage = usage
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = try c.decode(Double.self, forKey: .t)
        model = try c.decode(String.self, forKey: .m)
        usage = TokenUsage(
            inputTokens: try c.decodeIfPresent(Int.self, forKey: .i) ?? 0,
            outputTokens: try c.decodeIfPresent(Int.self, forKey: .o) ?? 0,
            cacheWrite5mTokens: try c.decodeIfPresent(Int.self, forKey: .w5) ?? 0,
            cacheWrite1hTokens: try c.decodeIfPresent(Int.self, forKey: .w1) ?? 0,
            cacheReadTokens: try c.decodeIfPresent(Int.self, forKey: .r) ?? 0,
            webSearchRequests: try c.decodeIfPresent(Int.self, forKey: .s) ?? 0,
            isFast: try c.decodeIfPresent(Bool.self, forKey: .f) ?? false,
            isUSInference: try c.decodeIfPresent(Bool.self, forKey: .u) ?? false
        )
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(time, forKey: .t)
        try c.encode(model, forKey: .m)
        if usage.inputTokens != 0 { try c.encode(usage.inputTokens, forKey: .i) }
        if usage.outputTokens != 0 { try c.encode(usage.outputTokens, forKey: .o) }
        if usage.cacheWrite5mTokens != 0 { try c.encode(usage.cacheWrite5mTokens, forKey: .w5) }
        if usage.cacheWrite1hTokens != 0 { try c.encode(usage.cacheWrite1hTokens, forKey: .w1) }
        if usage.cacheReadTokens != 0 { try c.encode(usage.cacheReadTokens, forKey: .r) }
        if usage.webSearchRequests != 0 { try c.encode(usage.webSearchRequests, forKey: .s) }
        if usage.isFast { try c.encode(true, forKey: .f) }
        if usage.isUSInference { try c.encode(true, forKey: .u) }
    }

    /// The same response logged several times (one line per content block while streaming,
    /// or copied into a resumed session): keep the largest counts and the earliest timestamp.
    func merged(with other: UsageRecord) -> UsageRecord {
        var u = usage
        let o = other.usage
        u.inputTokens = max(u.inputTokens, o.inputTokens)
        u.outputTokens = max(u.outputTokens, o.outputTokens)
        u.cacheWrite5mTokens = max(u.cacheWrite5mTokens, o.cacheWrite5mTokens)
        u.cacheWrite1hTokens = max(u.cacheWrite1hTokens, o.cacheWrite1hTokens)
        u.cacheReadTokens = max(u.cacheReadTokens, o.cacheReadTokens)
        u.webSearchRequests = max(u.webSearchRequests, o.webSearchRequests)
        u.isFast = u.isFast || o.isFast
        u.isUSInference = u.isUSInference || o.isUSInference
        return UsageRecord(time: min(time, other.time), model: model, usage: u)
    }
}

/// Minimal DTO for a Claude Code log line (unknown keys are ignored).
struct ClaudeLogLine: Decodable {
    var type: String?
    var timestamp: String?
    var requestId: String?
    var sessionId: String?
    var uuid: String?
    var message: Message?

    struct Message: Decodable {
        var id: String?
        var model: String?
        var usage: Usage?
    }

    struct Usage: Decodable {
        var input_tokens: Int?
        var output_tokens: Int?
        var cache_creation_input_tokens: Int?
        var cache_read_input_tokens: Int?
        var cache_creation: CacheCreation?
        var speed: String?
        var inference_geo: String?
        var server_tool_use: ServerToolUse?
    }

    struct CacheCreation: Decodable {
        var ephemeral_5m_input_tokens: Int?
        var ephemeral_1h_input_tokens: Int?
    }

    struct ServerToolUse: Decodable {
        var web_search_requests: Int?
    }
}

/// Thread-safe byte counter for scan progress.
final class ByteCounter: Sendable {
    private let storage = Atomic<Int64>(0)
    var value: Int64 { storage.load(ordering: .relaxed) }
    func add(_ n: Int) { storage.wrappingAdd(Int64(n), ordering: .relaxed) }
    func reset() { storage.store(0, ordering: .relaxed) }
}
