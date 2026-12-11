import Foundation

/// Claude Code's own copy of your plan limits: the numbers `/usage` shows. Claude Code keeps it in
/// `~/.claude.json` and refreshes it every few minutes while you use it, also from the desktop app.
///
/// Only the `cachedUsageUtilization` part of that file is looked at; the rest is never kept.
public struct ClaudeUsageCache: Sendable {
    public let file: URL

    public static let defaultFile = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude.json")

    public init(file: URL = ClaudeUsageCache.defaultFile) {
        self.file = file
    }

    func read(now: Date) -> (asOf: Date, windows: [LimitWindow])? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return Self.parse(data, now: now)
    }

    /// The limit windows in Claude Code's cache, and when Claude Code fetched them. Nil if there's none.
    static func parse(_ data: Data, now: Date) -> (asOf: Date, windows: [LimitWindow])? {
        // The file holds much more than this; pick the one part out before decoding it.
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let part = root["cachedUsageUtilization"] as? [String: Any],
              let partData = try? JSONSerialization.data(withJSONObject: part),
              let cache = try? JSONValue.decode(partData),
              let usage = cache["utilization"], usage.object != nil,
              let asOf = cache["fetchedAtMs", "fetched_at"]?.date
        else { return nil }

        var windows: [LimitWindow] = []
        /// `alwaysShow`: the 5-hour and weekly windows show even at 0%; per-model ones only once used.
        func add(id: String, label: String, seconds: Int, percent: Double?, resets: JSONValue?, alwaysShow: Bool) {
            guard let percent else { return }
            var used = percent
            var resetsAt = resets?.date
            if let r = resetsAt, r <= now {
                used = 0
                resetsAt = nil
            }
            guard alwaysShow || used > 0 else { return }
            windows.append(LimitWindow(id: id, label: label, usedPercent: used, resetsAt: resetsAt, windowSeconds: seconds))
        }

        if let limits = usage["limits"]?.array, !limits.isEmpty {
            // Newer shape: one entry per limit, including per-model weekly ones.
            for limit in limits {
                let percent = limit["percent_precise", "percent"]?.double
                switch limit["kind"]?.string {
                case "session":
                    add(id: "five_hour", label: "5-hour", seconds: 5 * 3600, percent: percent,
                        resets: limit["resets_at"], alwaysShow: true)
                case "weekly_all":
                    add(id: "seven_day", label: "Weekly", seconds: 7 * 86_400, percent: percent,
                        resets: limit["resets_at"], alwaysShow: true)
                case "weekly_scoped":
                    let scope = limit["scope"]
                    guard let name = scope?["model"]?["display_name", "id"]?.string
                            ?? scope?["surface"]?["display_name", "id"]?.string
                            ?? scope?["surface"]?.string
                    else { continue }
                    let key = name.lowercased().replacingOccurrences(of: " ", with: "_")
                    add(id: "seven_day_\(key)", label: "Weekly · \(name)", seconds: 7 * 86_400, percent: percent,
                        resets: limit["resets_at"], alwaysShow: false)
                default:
                    continue
                }
            }
        } else {
            let known: [(key: String, label: String, seconds: Int, always: Bool)] = [
                ("five_hour", "5-hour", 5 * 3600, true),
                ("seven_day", "Weekly", 7 * 86_400, true),
                ("seven_day_opus", "Weekly · Opus", 7 * 86_400, false),
                ("seven_day_sonnet", "Weekly · Sonnet", 7 * 86_400, false),
            ]
            for k in known {
                guard let w = usage[k.key], w.object != nil else { continue }
                add(id: k.key, label: k.label, seconds: k.seconds, percent: w["utilization_precise", "utilization"]?.double,
                    resets: w["resets_at"], alwaysShow: k.always)
            }
        }
        return windows.isEmpty ? nil : (asOf, windows)
    }
}

extension ClaudeStatusLine {
    /// Combines what the status line saved with Claude Code's `/usage` cache: each window comes from
    /// whichever is newer, and the 5-hour window is always there. Claude Code leaves a window out
    /// while it isn't running, which means nothing is used in it yet.
    static func merge(statusLine: PlanLimits?, cache: (asOf: Date, windows: [LimitWindow])?) -> PlanLimits? {
        let lineAsOf: Date? = if case let .claudeCode(asOf)? = statusLine?.source { asOf } else { nil }
        var sources: [(asOf: Date, windows: [LimitWindow])] = []
        if let statusLine, let lineAsOf, !statusLine.windows.isEmpty { sources.append((lineAsOf, statusLine.windows)) }
        if let cache { sources.append(cache) }
        guard !sources.isEmpty else { return nil }
        sources.sort { $0.asOf > $1.asOf }

        var windows: [LimitWindow] = []
        for source in sources {
            for w in source.windows where !windows.contains(where: { $0.id == w.id }) { windows.append(w) }
        }
        if !windows.contains(where: { $0.id == "five_hour" }) {
            windows.append(LimitWindow(id: "five_hour", label: "5-hour", usedPercent: 0, resetsAt: nil, windowSeconds: 5 * 3600))
        }
        func rank(_ w: LimitWindow) -> Int { w.id == "five_hour" ? 0 : (w.id == "seven_day" ? 1 : 2) }
        windows = windows.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
        return PlanLimits(planName: nil, windows: windows, extra: nil, credits: nil,
                          source: .claudeCode(asOf: sources[0].asOf), note: nil)
    }
}
