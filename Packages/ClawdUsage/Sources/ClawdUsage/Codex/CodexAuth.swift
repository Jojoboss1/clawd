import Foundation

enum CodexPaths {
    /// `$CODEX_HOME` or `~/.codex`.
    static var defaultHome: URL {
        if let env = ProcessInfo.processInfo.environment["CODEX_HOME"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        return URL.homeDirectory.appending(path: ".codex", directoryHint: .isDirectory)
    }

    static func sessions(_ home: URL) -> URL { home.appending(path: "sessions", directoryHint: .isDirectory) }
    static func auth(_ home: URL) -> URL { home.appending(path: "auth.json", directoryHint: .notDirectory) }
    static func config(_ home: URL) -> URL { home.appending(path: "config.toml", directoryHint: .notDirectory) }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}

/// `~/.codex/auth.json` (ChatGPT login). Clawd never refreshes these tokens.
struct CodexAuth: Sendable, Equatable {
    var authMode: String?
    var accessToken: String?
    var accountId: String?
    var hasAPIKey: Bool

    static func load(codexHome: URL) throws(UsageError) -> CodexAuth {
        guard let data = try? Data(contentsOf: CodexPaths.auth(codexHome)) else { throw .notConfigured }
        return try parse(data)
    }

    static func parse(_ data: Data) throws(UsageError) -> CodexAuth {
        guard let json = try? JSONValue.decode(data), json.object != nil else {
            throw .decoding("Codex auth.json isn't valid JSON.")
        }
        let tokens = json["tokens"]
        let access = tokens?["access_token", "accessToken"]?.string
        var account = tokens?["account_id", "accountId"]?.string
        if account == nil {
            for token in [access, tokens?["id_token", "idToken"]?.string].compactMap({ $0 }) {
                if let claim = JWT.payload(token)?["https://api.openai.com/auth"]?["chatgpt_account_id"]?.string {
                    account = claim
                    break
                }
            }
        }
        return CodexAuth(
            authMode: json["auth_mode", "authMode"]?.string,
            accessToken: (access?.isEmpty ?? true) ? nil : access,
            accountId: account,
            hasAPIKey: !(json["OPENAI_API_KEY"]?.string?.isEmpty ?? true)
        )
    }

    /// `exp` claim of the access token.
    var accessTokenExpiry: Date? { accessToken.flatMap(JWT.expiry) }
}

enum JWT {
    /// Decodes the (unverified) payload of a JWT.
    static func payload(_ token: String) -> JSONValue? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 { b64 += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return try? JSONValue.decode(data)
    }

    static func expiry(_ token: String) -> Date? {
        guard let exp = payload(token)?["exp"]?.double, exp > 0 else { return nil }
        return Date(timeIntervalSince1970: exp)
    }
}

enum CodexConfig {
    /// Top-level `chatgpt_base_url = "..."` from `config.toml` (before any `[section]`).
    static func chatGPTBaseURL(codexHome: URL) -> String? {
        guard let text = try? String(contentsOf: CodexPaths.config(codexHome), encoding: .utf8) else { return nil }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { break }
            guard line.hasPrefix("chatgpt_base_url") else { continue }
            let afterKey = line.dropFirst("chatgpt_base_url".count).trimmingCharacters(in: .whitespaces)
            guard afterKey.hasPrefix("=") else { continue }
            var value = afterKey.dropFirst().trimmingCharacters(in: .whitespaces)
            if let hash = value.range(of: " #") { value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
            if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Mirrors Codex: `…/backend-api` bases use `/wham/usage`, others `/api/codex/usage`.
    static func usageURL(baseURL: String?) -> URL? {
        var base = (baseURL ?? "https://chatgpt.com/backend-api").trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        if (base.hasPrefix("https://chatgpt.com") || base.hasPrefix("https://chat.openai.com")), !base.contains("/backend-api") {
            base += "/backend-api"
        }
        let path = base.contains("/backend-api") ? "/wham/usage" : "/api/codex/usage"
        return URL(string: base + path)
    }
}
