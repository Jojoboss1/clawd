import Foundation

/// One token-usage increment from a Codex rollout file.
struct CodexUsageEvent: Sendable, Equatable {
    var date: Date
    var model: String
    var inputTokens: Int
    var cachedInputTokens: Int
    var outputTokens: Int
    var reasoningOutputTokens: Int
    var totalTokens: Int
}

/// Cumulative token totals as logged by Codex (`info.total_token_usage`).
struct CodexTokenTotals: Decodable, Sendable, Equatable {
    var input_tokens: Int?
    var cached_input_tokens: Int?
    var output_tokens: Int?
    var reasoning_output_tokens: Int?
    var total_tokens: Int?

    var input: Int { input_tokens ?? 0 }
    var cached: Int { cached_input_tokens ?? 0 }
    var output: Int { output_tokens ?? 0 }
    var reasoning: Int { reasoning_output_tokens ?? 0 }
    var total: Int { total_tokens ?? (input + output) }
}

/// Parsing of `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`.
enum CodexRollout {
    static let note = "ChatGPT chat message caps aren't available via any API."

    // MARK: Files

    struct RolloutFile: Sendable {
        var url: URL
        var info: JSONLTail.FileInfo
    }

    /// All rollout files, newest modification first.
    static func rolloutFiles(sessionsDir: URL, modifiedAfter: Date? = nil) -> [RolloutFile] {
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [RolloutFile] = []
        for case let url as URL in enumerator
        where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
            guard let info = JSONLTail.info(url.path) else { continue }
            if let modifiedAfter, info.modified < modifiedAfter { continue }
            files.append(RolloutFile(url: url, info: info))
        }
        return files.sorted { $0.info.modified > $1.info.modified }
    }

    // MARK: Rate limits

    struct RateLimitSample: Sendable {
        var rateLimits: JSONValue
        var asOf: Date
    }

    private static let tokenCountNeedle = Array(#""token_count""#.utf8)
    private static let rateLimitsNeedle = Array(#""rate_limits""#.utf8)

    /// The most recent `token_count` event carrying `rate_limits`, searching the newest files first.
    static func latestRateLimits(sessionsDir: URL, maxFiles: Int = 25) -> RateLimitSample? {
        var best: RateLimitSample?
        for file in rolloutFiles(sessionsDir: sessionsDir).prefix(maxFiles) {
            // Files are newest-modified first: once a sample is newer than this file's mtime, stop.
            if let best, best.asOf >= file.info.modified { break }
            guard let sample = latestRateLimits(in: file.url, fallbackDate: file.info.modified) else { continue }
            if best == nil || sample.asOf > best!.asOf { best = sample }
        }
        return best
    }

    /// Reads one file backwards to the last `token_count` event with non-null `rate_limits`.
    static func latestRateLimits(in url: URL, fallbackDate: Date? = nil) -> RateLimitSample? {
        let decoder = JSONDecoder()
        var found: RateLimitSample?
        try? JSONLTail.forEachLineReversed(in: url) { line in
            guard JSONLTail.contains(line, tokenCountNeedle), JSONLTail.contains(line, rateLimitsNeedle),
                  let base = line.baseAddress else { return false }
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let dto = try? decoder.decode(RateLimitLine.self, from: data),
                  dto.payload?.type == "token_count",
                  let limits = dto.payload?.rate_limits, limits.object != nil,
                  limits["primary", "secondary"] != nil
            else { return false }
            let asOf = dto.timestamp.flatMap(ISODates.parse) ?? fallbackDate ?? Date.distantPast
            found = RateLimitSample(rateLimits: limits, asOf: asOf)
            return true
        }
        return found
    }

    private struct RateLimitLine: Decodable {
        var timestamp: String?
        var payload: Payload?

        struct Payload: Decodable {
            var type: String?
            var rate_limits: JSONValue?

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                type = try? c.decodeIfPresent(String.self, forKey: .type)
                rate_limits = try? c.decodeIfPresent(JSONValue.self, forKey: .rate_limits)
            }

            enum CodingKeys: String, CodingKey { case type, rate_limits }
        }
    }

    // MARK: Mapping (shared by the live `wham/usage` response and log snapshots)

    /// Maps either a live usage response (`plan_type`, `rate_limit.primary_window`, `credits`) or a
    /// logged `rate_limits` object (`primary`, `secondary`, `credits`, `plan_type`) to `PlanLimits`.
    /// `reference` anchors relative reset times (`reset_after_seconds`); windows whose reset time is
    /// already in the past are reported as 0% used.
    static func planLimits(from root: JSONValue, reference: Date, now: Date, source: DataSource) -> PlanLimits {
        let rateLimit = root.value(["rate_limit", "rateLimit", "rate_limits", "rateLimits"]) ?? root
        var windows: [LimitWindow] = []
        let slots: [(keys: [String], fallbackID: String)] = [
            (["primary_window", "primaryWindow", "primary"], "codex_primary"),
            (["secondary_window", "secondaryWindow", "secondary"], "codex_secondary"),
        ]
        for slot in slots {
            guard let value = rateLimit.value(slot.keys),
                  var w = window(from: value, fallbackID: slot.fallbackID, reference: reference, now: now) else { continue }
            if windows.contains(where: { $0.id == w.id }) { w.id += "_2" }
            windows.append(w)
        }
        windows.sort { ($0.windowSeconds ?? .max) < ($1.windowSeconds ?? .max) }

        var credits: Credits?
        if let c = root.value(["credits"]) ?? rateLimit.value(["credits"]), c.object != nil {
            credits = Credits(
                hasCredits: c["has_credits", "hasCredits"]?.bool ?? false,
                unlimited: c["unlimited"]?.bool ?? false,
                balance: c["balance"]?.string
            )
        }
        let plan = root.value(["plan_type", "planType"]) ?? rateLimit.value(["plan_type", "planType"])
        return PlanLimits(
            planName: PlanNames.display(plan?.string),
            windows: windows,
            extra: nil,
            credits: credits,
            source: source,
            note: note
        )
    }

    static func window(from value: JSONValue, fallbackID: String, reference: Date, now: Date) -> LimitWindow? {
        guard value.object != nil, let used = value["used_percent", "usedPercent"]?.double else { return nil }
        var seconds = value["limit_window_seconds", "limitWindowSeconds"]?.int
        if seconds == nil, let minutes = value["window_minutes", "windowMinutes"]?.int { seconds = minutes * 60 }
        var resetsAt = value["reset_at", "resetAt", "resets_at", "resetsAt"]?.date
        if resetsAt == nil, let after = value["reset_after_seconds", "resetAfterSeconds", "resets_in_seconds", "resetsInSeconds"]?.double {
            resetsAt = reference.addingTimeInterval(after)
        }
        var usedPercent = used
        if let r = resetsAt, r < now {
            // The window has reset since this value was recorded; the next reset time is unknown.
            usedPercent = 0
            resetsAt = nil
        }
        let minutes = seconds.map { $0 / 60 }
        return LimitWindow(
            id: minutes.map { "codex_\($0)m" } ?? fallbackID,
            label: minutes.map(label(minutes:)) ?? (fallbackID == "codex_primary" ? "Short window" : "Long window"),
            usedPercent: usedPercent,
            resetsAt: resetsAt,
            windowSeconds: seconds
        )
    }

    /// Labels windows by LENGTH: 300 → "5-hour", 10080 → "Weekly", 43200 → "Monthly".
    static func label(minutes: Int) -> String {
        switch minutes {
        case 300: return "5-hour"
        case 10_080: return "Weekly"
        case 43_200: return "Monthly"
        default:
            if minutes > 0, minutes % 1440 == 0 { return "\(minutes / 1440)-day" }
            if minutes > 0, minutes % 60 == 0 { return "\(minutes / 60)-hour" }
            return "\(minutes)-min"
        }
    }

    // MARK: Token usage

    private static let turnContextNeedle = Array(#""turn_context""#.utf8)
    private static let usageRecordNeedle = Array(#""token_usage_record""#.utf8)

    /// Per-file token increments: deltas of the cumulative `total_token_usage` of successive
    /// `token_count` events (duplicates yield no delta; a counter reset counts the new total).
    /// The model comes from the latest preceding `turn_context` (or `token_usage_record`) line.
    static func tokenEvents(in url: URL) -> [CodexUsageEvent] {
        let decoder = JSONDecoder()
        var events: [CodexUsageEvent] = []
        var model = "unknown"
        var previous: CodexTokenTotals?
        _ = try? JSONLTail.forEachLine(in: url, from: 0) { line in
            let isTokenCount = JSONLTail.contains(line, tokenCountNeedle)
            guard isTokenCount || JSONLTail.contains(line, turnContextNeedle) || JSONLTail.contains(line, usageRecordNeedle),
                  let base = line.baseAddress else { return }
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let dto = try? decoder.decode(UsageLine.self, from: data) else { return }
            switch dto.type {
            case "turn_context", "token_usage_record":
                if let m = dto.payload?.model, !m.isEmpty { model = m }
            case "event_msg" where dto.payload?.type == "token_count":
                guard let totals = dto.payload?.info?.total_token_usage,
                      let date = dto.timestamp.flatMap(ISODates.parse) else { return }
                defer { previous = totals }
                var delta = totals
                if let prev = previous {
                    if prev == totals { return }
                    let decreased = totals.input < prev.input || totals.output < prev.output || totals.total < prev.total
                    if !decreased {
                        delta = CodexTokenTotals(
                            input_tokens: totals.input - prev.input,
                            cached_input_tokens: max(0, totals.cached - prev.cached),
                            output_tokens: totals.output - prev.output,
                            reasoning_output_tokens: max(0, totals.reasoning - prev.reasoning),
                            total_tokens: totals.total - prev.total
                        )
                    }
                }
                guard delta.total > 0 || delta.input > 0 || delta.output > 0 else { return }
                events.append(CodexUsageEvent(
                    date: date,
                    model: model,
                    inputTokens: delta.input,
                    cachedInputTokens: delta.cached,
                    outputTokens: delta.output,
                    reasoningOutputTokens: delta.reasoning,
                    totalTokens: delta.total
                ))
            default:
                return
            }
        }
        return events
    }

    private struct UsageLine: Decodable {
        var timestamp: String?
        var type: String?
        var payload: Payload?

        struct Payload: Decodable {
            var type: String?
            var model: String?
            var info: Info?

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                type = try? c.decodeIfPresent(String.self, forKey: .type)
                model = try? c.decodeIfPresent(String.self, forKey: .model)
                info = try? c.decodeIfPresent(Info.self, forKey: .info)
            }

            enum CodingKeys: String, CodingKey { case type, model, info }
        }

        struct Info: Decodable {
            var total_token_usage: CodexTokenTotals?
        }
    }
}
