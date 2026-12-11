import Foundation
import Testing
@testable import ClawdCore

@Suite("Activity log tails")
struct ActivityTests {
    func tempFile(_ lines: [String], trailingNewline: Bool = true) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "clawd-\(UUID().uuidString).jsonl")
        var text = lines.joined(separator: "\n")
        if trailingNewline { text += "\n" }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    let ts = "2026-12-11T08:00:00.000Z"

    @Test func claudeToolUseIsWorkingWithCategory() throws {
        let url = try tempFile([
            #"{"type":"user","message":{"role":"user","content":"hi"},"timestamp":"\#(ts)"}"#,
            #"{"type":"assistant","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"t1","name":"Grep","input":{}}]},"timestamp":"\#(ts)"}"#,
            #"{"type":"data-flow-records","v":1}"#,
            #"{"type":"custom-title","title":"x"}"#,
        ])
        let s = try #require(LogTail.claudeState(url: url))
        #expect(s.phase == .toolRunning)
        #expect(s.category == .reading)
        #expect(s.timestamp != nil)
    }

    @Test func claudeEndTurnIsFinished() throws {
        let url = try tempFile([
            #"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"Bash"}]},"timestamp":"\#(ts)"}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]},"timestamp":"\#(ts)"}"#,
            #"{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"done"}]},"timestamp":"\#(ts)"}"#,
            #"{"type":"last-prompt","x":1}"#,
        ])
        #expect(LogTail.claudeState(url: url)?.phase == .finished)
    }

    @Test func claudeToolResultMeansWaitingOnModel() throws {
        let url = try tempFile([
            #"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"Edit"}]},"timestamp":"\#(ts)"}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"\"type\":\"assistant\" inside a string"}]},"timestamp":"\#(ts)"}"#,
        ])
        #expect(LogTail.claudeState(url: url)?.phase == .waitingOnModel)
    }

    @Test func partialTrailingLineIsIgnored() throws {
        let url = try tempFile([
            #"{"type":"assistant","message":{"stop_reason":"end_turn","content":[]},"timestamp":"\#(ts)"}"#,
            #"{"type":"user","message":{"content":"still being wri"#,
        ], trailingNewline: false)
        #expect(LogTail.claudeState(url: url)?.phase == .finished)
    }

    @Test func interruptedIsFinished() throws {
        let url = try tempFile([
            #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]},"timestamp":"\#(ts)"}"#,
        ])
        #expect(LogTail.claudeState(url: url)?.phase == .finished)
    }

    @Test func hugeLinesAcrossChunksAreRead() throws {
        let big = String(repeating: "x", count: 300_000)
        let url = try tempFile([
            #"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"thinking","thinking":"\#(big)"},{"type":"tool_use","name":"WebSearch"}]},"timestamp":"\#(ts)"}"#,
            #"{"type":"atis-latch","atis":1}"#,
        ])
        let s = try #require(LogTail.claudeState(url: url))
        #expect(s.category == .searching)
    }

    @Test func codexTaskStates() throws {
        let started = try tempFile([
            #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"\#(ts)","type":"response_item","payload":{"type":"custom_tool_call","name":"exec"}}"#,
            #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count"}}"#,
        ])
        let s = try #require(LogTail.codexState(url: started))
        #expect(s.phase == .working)
        #expect(s.category == .running)

        let done = try tempFile([
            #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_complete"}}"#,
        ])
        #expect(LogTail.codexState(url: done)?.phase == .finished)
    }

    @Test func trackerBusyAndTimeout() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "clawd-root-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date()
        let stamp = now.formatted(.iso8601)
        let file = root.appending(path: "s.jsonl")
        try (#"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"Bash"}]},"timestamp":"\#(stamp)"}"# + "\n")
            .write(to: file, atomically: true, encoding: .utf8)
        let tracker = ActivityTracker(claudeRoots: [root], codexRoots: [])
        await tracker.ingest(paths: [file.path], now: now)
        let snap = await tracker.snapshot(now: now)
        #expect(snap.claude.busy)
        #expect(snap.primary?.category == .running)
        let later = await tracker.snapshot(now: now.addingTimeInterval(601))
        #expect(!later.claude.busy)
    }

    // MARK: Messages you send

    func stamp(_ seconds: Int) -> String { "2026-12-11T08:00:\(String(format: "%02d", seconds)).000Z" }
    func date(_ seconds: Int) -> Date { LogTail.parseDate(stamp(seconds))! }

    func claudeUser(_ content: String, at s: Int, meta: Bool = false) -> String {
        #"{"type":"user",\#(meta ? #""isMeta":true,"# : "")"message":{"role":"user","content":\#(content)},"timestamp":"\#(stamp(s))"}"#
    }
    func claudeAssistant(_ stop: String, tool: String? = nil, at s: Int) -> String {
        let content = tool.map { #"[{"type":"tool_use","name":"\#($0)"}]"# } ?? "[]"
        return #"{"type":"assistant","message":{"stop_reason":"\#(stop)","content":\#(content)},"timestamp":"\#(stamp(s))"}"#
    }
    func enqueue(_ content: String?, at s: Int) -> String {
        let c = content.map { #","content":"\#($0)""# } ?? ""
        return #"{"type":"queue-operation","operation":"enqueue"\#(c),"sessionId":"x","timestamp":"\#(stamp(s))"}"#
    }

    @Test func aPromptYouSendIsARequest() throws {
        let url = try tempFile([
            claudeAssistant("end_turn", at: 1),
            enqueue("fix it", at: 5),
            #"{"type":"queue-operation","operation":"dequeue","sessionId":"x","timestamp":"\#(stamp(5))"}"#,
            claudeUser(#""fix it please""#, at: 6),
            #"{"type":"attachment","attachment":{"type":"x"},"timestamp":"\#(stamp(6))"}"#,
        ])
        let s = try #require(LogTail.claudeState(url: url))
        #expect(s.phase == .waitingOnModel)
        #expect(s.promptAt == date(6))
    }

    @Test func pastedTextAndModelSlashCommandsAreRequests() throws {
        let list = try tempFile([claudeUser(#"[{"type":"image"},{"type":"text","text":"look"}]"#, at: 3)])
        #expect(LogTail.claudeState(url: list)?.promptAt == date(3))
        let command = try tempFile([
            claudeAssistant("end_turn", at: 1),
            claudeUser(#""<command-message>review</command-message>\n<command-name>/review</command-name>""#, at: 4),
            claudeUser(#"[{"type":"text","text":"Review the diff"}]"#, at: 4, meta: true),
        ])
        #expect(LogTail.claudeState(url: command)?.promptAt == date(4))
    }

    @Test func toolResultsBackgroundTasksAndLocalCommandsAreNotRequests() throws {
        let toolResult = try tempFile([
            claudeAssistant("tool_use", tool: "Bash", at: 1),
            claudeUser(#"[{"type":"tool_result","content":"ok"}]"#, at: 2),
        ])
        #expect(LogTail.claudeState(url: toolResult)?.promptAt == nil)

        let task = try tempFile([
            claudeAssistant("end_turn", at: 1),
            claudeUser(#""<task-notification>\n<task-id>b1</task-id>""#, at: 2),
        ])
        let t = try #require(LogTail.claudeState(url: task))
        #expect(t.phase == .waitingOnModel)   // Claude works on it, but you didn't ask
        #expect(t.promptAt == nil)

        // `/model` and `!ls` never reach the model: the turn before still counts.
        let local = try tempFile([
            claudeAssistant("end_turn", at: 1),
            claudeUser(#""<local-command-caveat>Caveat</local-command-caveat>""#, at: 2, meta: true),
            claudeUser(#""<command-name>/model</command-name>""#, at: 2),
            claudeUser(#""<local-command-stdout>Set model</local-command-stdout>""#, at: 2),
            claudeUser(#""<bash-input>ls</bash-input>""#, at: 3),
            claudeUser(#""<bash-stdout>a b</bash-stdout><bash-stderr></bash-stderr>""#, at: 3),
            enqueue("<task-notification>done</task-notification>", at: 4),
            enqueue(nil, at: 4),
        ])
        let l = try #require(LogTail.claudeState(url: local))
        #expect(l.phase == .finished)
        #expect(l.promptAt == nil)
    }

    @Test func aMessageQueuedWhileClaudeWorksIsARequest() throws {
        // The queued line can arrive together with Claude's next steps (one file event).
        let url = try tempFile([
            claudeUser(#""first""#, at: 0),
            claudeAssistant("tool_use", tool: "Read", at: 1),
            enqueue("also add tests", at: 7),
            claudeUser(#"[{"type":"tool_result","content":"file"}]"#, at: 8),
            claudeAssistant("tool_use", tool: "Edit", at: 9),
        ])
        let s = try #require(LogTail.claudeState(url: url))
        #expect(s.phase == .toolRunning)
        #expect(s.category == .editing)
        #expect(s.promptAt == date(7))

        // Sent right after a reply ended, before Claude Code picks it up: already busy.
        let afterTurn = try tempFile([claudeAssistant("end_turn", at: 1), enqueue("next", at: 5)])
        let a = try #require(LogTail.claudeState(url: afterTurn))
        #expect(a.phase == .waitingOnModel)
        #expect(a.promptAt == date(5))
    }

    @Test func codexTurnStartIsARequest() throws {
        let url = try tempFile([
            #"{"timestamp":"\#(stamp(2))","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"\#(stamp(4))","type":"response_item","payload":{"type":"reasoning"}}"#,
        ])
        let s = try #require(LogTail.codexState(url: url))
        #expect(s.phase == .working)
        #expect(s.promptAt == date(2))
        #expect(s.timestamp == date(4))
        let done = try tempFile([
            #"{"timestamp":"\#(stamp(2))","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"\#(stamp(6))","type":"event_msg","payload":{"type":"task_complete"}}"#,
        ])
        #expect(LogTail.codexState(url: done)?.promptAt == nil)
    }

    @Test func trackerReportsEachRequestOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "clawd-root-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "s.jsonl")
        let sent = Date()
        func line(_ json: String) -> String { json + "\n" }
        let promptLine = #"{"type":"user","message":{"content":"go"},"timestamp":"\#(sent.formatted(.iso8601))"}"#
        try line(promptLine).write(to: file, atomically: true, encoding: .utf8)
        let tracker = ActivityTracker(claudeRoots: [root], codexRoots: [])

        await tracker.ingest(paths: [file.path], now: sent)
        let first = await tracker.snapshot(now: sent)
        #expect(first.claude.busy)
        #expect(first.newRequests(since: ActivitySnapshot(), now: sent) == [.claude])

        // Claude starts working: the prompt is no longer the last line, but it's the same request.
        let later = sent.addingTimeInterval(2)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line(#"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"Bash"}]},"timestamp":"\#(later.formatted(.iso8601))"}"#).utf8))
        try handle.close()
        await tracker.ingest(paths: [file.path], now: later)
        let second = await tracker.snapshot(now: later)
        #expect(second.claude.lastPrompt == first.claude.lastPrompt)
        #expect(second.newRequests(since: first, now: later).isEmpty)

        // At launch, a prompt from minutes ago isn't news.
        #expect(first.newRequests(since: ActivitySnapshot(), now: sent.addingTimeInterval(120)).isEmpty)
    }
}

