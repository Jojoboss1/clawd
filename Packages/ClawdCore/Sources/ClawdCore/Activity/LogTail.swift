import Foundation

/// What the end of one session log says about the agent writing it.
public struct TailState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Waiting for the model (a prompt or tool result was just written).
        case waitingOnModel
        /// The model asked for a tool and is waiting for it to finish.
        case toolRunning
        /// Generating / mid-turn.
        case working
        /// The turn ended.
        case finished
    }

    public var phase: Phase
    public var category: ActivityCategory
    public var timestamp: Date?
    /// When you last sent this session a message, if that was among its latest entries (a prompt, a
    /// message queued while it works, a slash command that asks the model, or a Codex turn starting).
    public var promptAt: Date?

    public init(phase: Phase, category: ActivityCategory, timestamp: Date?, promptAt: Date? = nil) {
        self.phase = phase
        self.category = category
        self.timestamp = timestamp
        self.promptAt = promptAt
    }

    public var isWorking: Bool { phase != .finished }
}

/// Reads the end of append-only JSONL logs. Only structural fields (type, stop_reason, tool names,
/// timestamps) are looked at — never prompt or code content.
public enum LogTail {
    /// Calls `visit` with complete lines from the end of the file backwards until it returns true
    /// (found) or `maxBytes` were scanned.
    public static func scanBackwards(url: URL, chunkSize: Int = 64 * 1024, maxBytes: Int = 6 * 1024 * 1024,
                                     visit: (Data) -> Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return }
        var position = end
        var carry = Data()   // partial line at the front of what we've read so far
        var scanned: UInt64 = 0
        var isFirstChunk = true
        while position > 0, scanned < UInt64(maxBytes) {
            let size = UInt64(min(UInt64(chunkSize), position))
            position -= size
            scanned += size
            try? handle.seek(toOffset: position)
            guard let chunk = try? handle.read(upToCount: Int(size)) else { return }
            var buffer = chunk
            buffer.append(carry)
            var lines = buffer.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            if isFirstChunk {
                // A trailing fragment without "\n" is still being written: ignore it.
                if let last = lines.last, !last.isEmpty, buffer.last != UInt8(ascii: "\n") { lines.removeLast() }
                isFirstChunk = false
            }
            // The first piece may be a partial line unless we reached the start of the file.
            if position > 0 {
                carry = lines.isEmpty ? Data() : Data(lines.removeFirst())
            } else {
                carry = Data()
            }
            for line in lines.reversed() where !line.isEmpty {
                if visit(Data(line)) { return }
            }
        }
    }

    // MARK: Claude Code

    private static let assistantMarker = Data("\"type\":\"assistant\"".utf8)
    private static let userMarker = Data("\"type\":\"user\"".utf8)
    private static let queueMarker = Data("\"queue-operation\"".utf8)
    private static let toolResultMarker = Data("\"type\":\"tool_result\"".utf8)
    /// How far back to look for a message you sent, once the state is known (lines, bytes).
    static let promptLookback = (lines: 40, bytes: 512 * 1024)

    public static func claudeState(url: URL) -> TailState? {
        var result: TailState?
        var requestAt: Date?
        var extraLines = 0, extraBytes = 0
        scanBackwards(url: url) { line in
            if let state = result {
                // The state is known; look a little further back for a message you sent (a coalesced
                // file event can bring it together with Claude's first steps).
                extraLines += 1
                extraBytes += line.count
                if requestAt == nil {
                    if line.range(of: queueMarker) != nil, let queued = parseClaudeQueueLine(line) {
                        requestAt = queued
                    } else if line.range(of: userMarker) != nil, line.range(of: toolResultMarker) == nil {
                        requestAt = parseClaudeLine(line)?.promptAt
                    }
                }
                if requestAt != nil || extraLines >= promptLookback.lines || extraBytes >= promptLookback.bytes {
                    var final = state
                    if let requestAt { final.promptAt = max(final.promptAt ?? .distantPast, requestAt) }
                    result = final
                    return true
                }
                return false
            }
            if line.range(of: queueMarker) != nil, let queued = parseClaudeQueueLine(line) {
                // A message you sent; it's written before Claude Code picks it up.
                if requestAt == nil { requestAt = queued }
                return false
            }
            guard line.range(of: assistantMarker) != nil || line.range(of: userMarker) != nil,
                  var state = parseClaudeLine(line) else { return false }
            if let queued = requestAt {
                state.promptAt = max(state.promptAt ?? .distantPast, queued)
                if state.phase == .finished, queued > (state.timestamp ?? .distantPast) {
                    state = TailState(phase: .waitingOnModel, category: .thinking, timestamp: queued, promptAt: queued)
                }
            }
            result = state
            return state.promptAt != nil
        }
        if result == nil, let requestAt {
            return TailState(phase: .waitingOnModel, category: .thinking, timestamp: requestAt, promptAt: requestAt)
        }
        return result
    }

    /// For a `queue-operation` line: `.some(date)` when it queues a message you typed (Claude Code writes
    /// these as soon as you hit send, also while it's busy), `.some(nil)` for other queue entries
    /// (background task results, agent messages, dequeues). `nil` if the line isn't a queue entry.
    static func parseClaudeQueueLine(_ line: Data) -> Date?? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "queue-operation"
        else { return nil }
        guard object["operation"] as? String == "enqueue", let text = object["content"] as? String,
              !fromAgentOrApp(text)
        else { return .some(nil) }
        return .some((object["timestamp"] as? String).flatMap(parseDate) ?? Date())
    }

    /// Interprets one Claude Code log line; nil if it isn't a conversational user/assistant line.
    public static func parseClaudeLine(_ line: Data) -> TailState? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String, type == "assistant" || type == "user"
        else { return nil }
        if object["isMeta"] as? Bool == true { return nil }
        let timestamp = (object["timestamp"] as? String).flatMap(parseDate)
        let message = object["message"] as? [String: Any] ?? [:]
        let content = message["content"]

        if type == "assistant" {
            let stop = message["stop_reason"] as? String
            var tool: String?
            if let items = content as? [[String: Any]] {
                for item in items where item["type"] as? String == "tool_use" {
                    tool = item["name"] as? String
                }
            }
            switch stop {
            case "tool_use":
                return TailState(phase: .toolRunning, category: tool.map(claudeCategory) ?? .thinking, timestamp: timestamp)
            case nil, "pause_turn":
                return TailState(phase: .working, category: .thinking, timestamp: timestamp)
            default:
                return TailState(phase: .finished, category: .thinking, timestamp: timestamp)
            }
        }

        var isToolResult = false
        var firstText = content as? String
        if let items = content as? [[String: Any]] {
            for item in items {
                if item["type"] as? String == "tool_result" { isToolResult = true }
                if let text = item["text"] as? String {
                    if text.contains("[Request interrupted by user") {
                        return TailState(phase: .finished, category: .thinking, timestamp: timestamp)
                    }
                    if firstText == nil { firstText = text }
                }
            }
        }
        if let text = firstText {
            if text.contains("[Request interrupted by user") { return TailState(phase: .finished, category: .thinking, timestamp: timestamp) }
            if isLocalOnly(text) { return nil }
        }
        // A tool result hands the turn back to the model, and background tasks or agents can start a
        // turn too; anything else here is a message you sent.
        let isYours = !isToolResult && !(firstText.map(fromAgentOrApp) ?? false)
        return TailState(phase: .waitingOnModel, category: .thinking, timestamp: timestamp,
                         promptAt: isYours ? (timestamp ?? Date()) : nil)
    }

    /// Entries that don't make Claude Code call the model: local slash commands (/model, /clear) and
    /// their output, and `!` shell mode. (A slash command that asks the model starts with `<command-message>`.)
    static func isLocalOnly(_ text: String) -> Bool {
        let t = text.drop { $0.isWhitespace }
        return ["<command-name>", "<local-command", "<bash-input>", "<bash-stdout>", "<bash-stderr>"]
            .contains { t.hasPrefix($0) }
    }

    /// Messages that background tasks, other agents or the app send on their own.
    static func fromAgentOrApp(_ text: String) -> Bool {
        let t = text.drop { $0.isWhitespace }
        return ["<task-notification", "<agent-message", "<side-sessions-event", "<ci-monitor-event"]
            .contains { t.hasPrefix($0) }
    }

    public static func claudeCategory(forTool name: String) -> ActivityCategory {
        switch name {
        case "Read", "Glob", "Grep", "LS", "NotebookRead", "LSP": return .reading
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return .editing
        case "Bash", "BashOutput", "KillShell", "KillBash", "Monitor", "PowerShell": return .running
        case "WebSearch", "WebFetch": return .searching
        case "Task", "Agent", "SendMessage", "Workflow": return .subagents
        default:
            let lower = name.lowercased()
            if lower.contains("browser") || lower.contains("navigate") || lower.contains("search") || lower.contains("fetch") { return .searching }
            if lower.hasPrefix("mcp__") { return .running }
            return .thinking
        }
    }

    // MARK: Codex

    private static let codexMarkers = ["task_started", "user_message", "task_complete", "turn_aborted", "function_call", "custom_tool_call"]
        .map { Data("\"\($0)\"".utf8) }

    public static func codexState(url: URL) -> TailState? {
        var tool: String?
        var latestTimestamp: Date?
        var result: TailState?
        scanBackwards(url: url) { line in
            if latestTimestamp == nil, let ts = quickTimestamp(line) { latestTimestamp = ts }
            guard codexMarkers.contains(where: { line.range(of: $0) != nil }),
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = object["payload"] as? [String: Any],
                  let ptype = payload["type"] as? String
            else { return false }
            switch ptype {
            case "function_call", "custom_tool_call":
                if tool == nil { tool = payload["name"] as? String }
                return false
            case "task_started", "user_message":
                // A turn starts when you send Codex something (older versions also log your message).
                let sentAt = (object["timestamp"] as? String).flatMap(parseDate) ?? latestTimestamp
                result = TailState(phase: .working, category: tool.map(codexCategory) ?? .thinking,
                                   timestamp: latestTimestamp ?? sentAt, promptAt: sentAt)
                return true
            case "task_complete", "turn_aborted":
                result = TailState(phase: .finished, category: .thinking,
                                   timestamp: (object["timestamp"] as? String).flatMap(parseDate))
                return true
            default:
                return false
            }
        }
        return result
    }

    public static func codexCategory(forTool name: String) -> ActivityCategory {
        switch name {
        case "exec", "shell", "exec_command", "local_shell", "container.exec", "write_stdin": return .running
        case "apply_patch", "edit", "write_file": return .editing
        case "web_search", "web.run", "search": return .searching
        case "read_file", "list_dir", "grep", "view_image": return .reading
        case "spawn_agent", "agent": return .subagents
        default: return .thinking
        }
    }

    // MARK: Dates

    static func parseDate(_ string: String) -> Date? {
        if let d = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) { return d }
        return try? Date.ISO8601FormatStyle().parse(string)
    }

    private static let timestampKey = Data("\"timestamp\":\"".utf8)

    /// Pulls `"timestamp":"…"` out of a line without decoding all of it.
    static func quickTimestamp(_ line: Data) -> Date? {
        guard let r = line.range(of: timestampKey) else { return nil }
        let rest = line[r.upperBound...]
        guard let close = rest.firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return String(data: line[r.upperBound..<close], encoding: .utf8).flatMap(parseDate)
    }
}
