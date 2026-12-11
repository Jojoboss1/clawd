import Foundation

/// Gets Claude plan limits the supported way, with no login or network.
///
/// Claude Code passes `rate_limits` (5-hour and 7-day used %, reset times as Unix seconds) to its
/// status line command after each reply, for Pro, Max and Ultra subscribers. Clawd's status line script
/// saves only that object to `limitsFile` and prints nothing. See code.claude.com/docs/en/statusline.
///
/// `install()` adds the script to Claude Code's `settings.json` and `uninstall()` takes it out again.
/// Both keep every other setting byte-for-byte, and neither touches a status line that isn't Clawd's.
public struct ClaudeStatusLine: Sendable {
    public enum State: Sendable, Equatable {
        case notInstalled
        case installed
        /// Claude Code already runs another status line command, which Clawd leaves alone.
        case otherCommand
    }

    public enum InstallError: Error, Sendable, Equatable {
        case otherStatusLine
        case unreadableSettings
        case writeFailed

        public var message: String {
            switch self {
            case .otherStatusLine:
                return "Claude Code already runs a status line command, so Clawd left it alone. Remove \"statusLine\" from ~/.claude/settings.json, then connect again."
            case .unreadableSettings:
                return "Clawd couldn't read ~/.claude/settings.json as JSON, so it didn't change it."
            case .writeFailed:
                return "Clawd couldn't save its status line script or Claude Code's settings."
            }
        }
    }

    public static let defaultSettingsFile = URL.homeDirectory
        .appending(path: ".claude", directoryHint: .isDirectory)
        .appending(path: "settings.json", directoryHint: .notDirectory)

    public let settingsFile: URL
    public let supportDirectory: URL

    public var scriptFile: URL { supportDirectory.appending(path: "claude-statusline.sh", directoryHint: .notDirectory) }
    public var limitsFile: URL { supportDirectory.appending(path: "claude-limits.json", directoryHint: .notDirectory) }
    var backupFile: URL { settingsFile.deletingLastPathComponent().appending(path: "settings.json.clawd-backup") }

    static let scriptName = "claude-statusline.sh"

    public init(settingsFile: URL = ClaudeStatusLine.defaultSettingsFile, supportDirectory: URL) {
        self.settingsFile = settingsFile
        self.supportDirectory = supportDirectory
    }

    // MARK: - State

    public func state() -> State {
        guard let data = try? Data(contentsOf: settingsFile),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusLine = root["statusLine"] else { return .notInstalled }
        return Self.isClawd(statusLine) ? .installed : .otherCommand
    }

    static func isClawd(_ statusLine: Any) -> Bool {
        guard let object = statusLine as? [String: Any], let command = object["command"] as? String else { return false }
        return command.contains(scriptName) && command.contains("Clawd")
    }

    /// The shell command Claude Code runs. `/bin/sh` means the script needs no execute bit.
    var command: String { "/bin/sh " + Self.shellQuote(scriptFile.path) }

    /// What the script does: keep only `rate_limits`, replace the file in one step, print nothing.
    var script: String {
        let out = Self.shellQuote(limitsFile.path)
        return """
        #!/bin/sh
        # Added by Clawd ("Connect Claude plan"). Claude Code sends this script its status as JSON.
        # It saves only the plan limits (rate_limits: used % and reset times) for Clawd's usage panel,
        # and prints nothing. To remove it, use Disconnect in Clawd's settings.
        out=\(out)
        tmp="$out.$$.tmp"
        /usr/bin/plutil -extract rate_limits json -o "$tmp" - 2>/dev/null && /bin/mv -f "$tmp" "$out"
        /bin/rm -f "$tmp"
        exit 0

        """
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Install / uninstall

    /// Writes the script and adds it as Claude Code's status line. Safe to call again.
    public func install() throws(InstallError) {
        let text: String
        if FileManager.default.fileExists(atPath: settingsFile.path) {
            guard let data = try? Data(contentsOf: settingsFile), let s = String(data: data, encoding: .utf8) else {
                throw .unreadableSettings
            }
            text = s
        } else {
            text = ""
        }
        let root: [String: Any]
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            root = [:]
        } else {
            guard let data = text.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw .unreadableSettings
            }
            root = parsed
        }
        if let existing = root["statusLine"], !Self.isClawd(existing) { throw .otherStatusLine }

        try writeScript()
        guard root["statusLine"] == nil else { return }

        var updated = insertingStatusLine(into: text)
        if !Self.isValidInstall(updated, original: root) {
            var copy = root
            copy["statusLine"] = ["type": "command", "command": command]
            guard let data = try? JSONSerialization.data(withJSONObject: copy, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                  let s = String(data: data, encoding: .utf8) else { throw .writeFailed }
            updated = s + "\n"
        }
        if FileManager.default.fileExists(atPath: settingsFile.path) {
            try? FileManager.default.removeItem(at: backupFile)
            try? FileManager.default.copyItem(at: settingsFile, to: backupFile)
        }
        try write(updated, to: settingsFile)
    }

    /// Takes Clawd's status line out of Claude Code's settings and deletes the script and saved limits.
    /// Leaves a status line that isn't Clawd's alone.
    public func uninstall() throws(InstallError) {
        defer {
            try? FileManager.default.removeItem(at: scriptFile)
            try? FileManager.default.removeItem(at: limitsFile)
        }
        guard let data = try? Data(contentsOf: settingsFile), let text = String(data: data, encoding: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        guard let statusLine = root["statusLine"], Self.isClawd(statusLine) else { return }

        var expected = root
        expected.removeValue(forKey: "statusLine")
        var updated: String?
        for snippet in insertedSnippets() where text.contains(snippet) {
            let candidate = text.replacingOccurrences(of: snippet, with: "")
            if Self.parses(candidate, to: expected) { updated = candidate; break }
        }
        if updated == nil {
            guard let data = try? JSONSerialization.data(withJSONObject: expected, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                  let s = String(data: data, encoding: .utf8) else { throw .writeFailed }
            updated = s + "\n"
        }
        try write(updated!, to: settingsFile)
    }

    // MARK: - Text editing (keeps the user's formatting)

    private var jsonCommand: String {
        let data = (try? JSONEncoder().encode(command)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private func block(indent: String) -> String {
        "{\n\(indent)  \"type\": \"command\",\n\(indent)  \"command\": \(jsonCommand)\n\(indent)}"
    }

    private var compactBlock: String { "{\"type\": \"command\", \"command\": \(jsonCommand)}" }

    /// The exact pieces `insertingStatusLine` may add, so `uninstall` can take them out again.
    private func insertedSnippets() -> [String] {
        var snippets: [String] = []
        for indent in ["  ", "    ", "\t", " ", "   "] {
            snippets.append("\n\(indent)\"statusLine\": \(block(indent: indent)),")
        }
        snippets.append("\"statusLine\": \(compactBlock), ")
        return snippets
    }

    func insertingStatusLine(into text: String) -> String {
        guard let brace = text.firstIndex(of: "{") else {
            return "{\n  \"statusLine\": \(block(indent: "  "))\n}\n"
        }
        let afterBrace = text.index(after: brace)
        let rest = text[afterBrace...]
        let whitespace = rest.prefix { $0.isWhitespace }
        let afterWhitespace = rest.dropFirst(whitespace.count)
        if afterWhitespace.first == "}" {
            // Empty object: replace it with one that holds only the status line.
            let close = afterWhitespace.startIndex
            return String(text[..<brace]) + "{\n  \"statusLine\": \(block(indent: "  "))\n}" + String(text[text.index(after: close)...])
        }
        let insertion: String
        if let newline = whitespace.lastIndex(of: "\n") {
            let indent = String(whitespace[whitespace.index(after: newline)...])
            insertion = "\n\(indent)\"statusLine\": \(block(indent: indent)),"
        } else {
            insertion = "\"statusLine\": \(compactBlock), "
        }
        return String(text[..<afterBrace]) + insertion + String(rest)
    }

    private static func isValidInstall(_ text: String, original: [String: Any]) -> Bool {
        guard let data = text.data(using: .utf8),
              var parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusLine = parsed.removeValue(forKey: "statusLine"), isClawd(statusLine) else { return false }
        return NSDictionary(dictionary: parsed).isEqual(to: original)
    }

    private static func parses(_ text: String, to expected: [String: Any]) -> Bool {
        guard let data = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return NSDictionary(dictionary: parsed).isEqual(to: expected)
    }

    private func writeScript() throws(InstallError) {
        do {
            try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            try Data(script.utf8).write(to: scriptFile, options: .atomic)
        } catch {
            throw .writeFailed
        }
    }

    private func write(_ text: String, to url: URL) throws(InstallError) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            throw .writeFailed
        }
    }

    // MARK: - Reading the saved limits

    private static let knownWindows: [(key: String, label: String, seconds: Int)] = [
        ("five_hour", "5-hour", 5 * 3600),
        ("seven_day", "Weekly", 7 * 86_400),
        ("seven_day_opus", "Weekly · Opus", 7 * 86_400),
        ("seven_day_sonnet", "Weekly · Sonnet", 7 * 86_400),
    ]

    /// Maps the saved `rate_limits` object. A window whose reset time has passed counts as reset (0% used),
    /// because the file only changes when Claude Code replies.
    static func parseLimits(_ data: Data, asOf: Date, now: Date) throws(UsageError) -> PlanLimits {
        guard let json = try? JSONValue.decode(data), let root = json.object else {
            throw .decoding("Saved Claude limits aren't a JSON object.")
        }
        var windows: [LimitWindow] = []
        var seen = Set<String>()
        func add(_ key: String, _ label: String, _ seconds: Int) {
            guard let value = root[key], value.object != nil,
                  let used = value["used_percentage", "utilization", "used_percent"]?.double else { return }
            var resetsAt = value["resets_at", "resetsAt"]?.date
            var percent = used
            if let r = resetsAt, r <= now {
                percent = 0
                resetsAt = nil
            }
            windows.append(LimitWindow(id: key, label: label, usedPercent: percent, resetsAt: resetsAt, windowSeconds: seconds))
        }
        for known in knownWindows {
            seen.insert(known.key)
            add(known.key, known.label, known.seconds)
        }
        for key in root.keys.sorted() where !seen.contains(key) {
            if let (label, seconds) = derivedLabel(for: key) { add(key, label, seconds) }
        }
        return PlanLimits(planName: nil, windows: windows, extra: nil, credits: nil, source: .claudeCode(asOf: asOf), note: nil)
    }

    private static func derivedLabel(for key: String) -> (String, Int)? {
        let parts: (prefix: String, label: String, seconds: Int)
        if key.hasPrefix("seven_day_") {
            parts = ("seven_day_", "Weekly", 7 * 86_400)
        } else if key.hasPrefix("five_hour_") {
            parts = ("five_hour_", "5-hour", 5 * 3600)
        } else {
            return nil
        }
        let suffix = key.dropFirst(parts.prefix.count)
            .split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
        return (suffix.isEmpty ? parts.label : "\(parts.label) · \(suffix)", parts.seconds)
    }
}
