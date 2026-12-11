import Foundation
import Synchronization
@testable import ClawdUsage

// MARK: - Mock HTTP

/// Records requests and answers them with a handler. Never touches the network.
final class MockHTTPClient: HTTPClient, Sendable {
    struct Reply: Sendable {
        var status: Int
        var headers: [String: String] = [:]
        var body: Data

        init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
            self.status = status
            self.headers = headers
            self.body = body
        }

        init(status: Int = 200, headers: [String: String] = [:], json: String) {
            self.init(status: status, headers: headers, body: Data(json.utf8))
        }
    }

    typealias Handler = @Sendable (URLRequest) throws -> Reply
    private let state: Mutex<[URLRequest]> = Mutex([])
    private let handler: Handler

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    /// Answers every request with the same reply.
    convenience init(reply: Reply) {
        self.init { _ in reply }
    }

    /// Answers requests in order; the last reply repeats.
    convenience init(sequence: [Reply]) {
        let counter = Mutex(0)
        self.init { _ in
            let index = counter.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            return sequence[min(index, sequence.count - 1)]
        }
    }

    var requests: [URLRequest] { state.withLock { $0 } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        state.withLock { $0.append(request) }
        let reply = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        return (reply.body, response)
    }
}

// MARK: - Mock Keychain

final class MockKeychain: KeychainClient, Sendable {
    struct Read: Sendable, Equatable {
        var service: String
        var account: String?
        var interactive: Bool
    }

    struct State: Sendable {
        var items: [String: Data] = [:]
        var nonInteractiveError: KeychainError?
        var interactiveError: KeychainError?
        var reads: [Read] = []
    }

    private let state = Mutex(State())

    init(items: [String: Data] = [:]) {
        state.withLock { $0.items = items }
    }

    func set(_ data: Data?, service: String, account: String) {
        state.withLock { $0.items["\(service)|\(account)"] = data }
    }

    func failNonInteractive(with error: KeychainError?) {
        state.withLock { $0.nonInteractiveError = error }
    }

    func failInteractive(with error: KeychainError?) {
        state.withLock { $0.interactiveError = error }
    }

    var reads: [Read] { state.withLock { $0.reads } }
    var items: [String: Data] { state.withLock { $0.items } }

    func readGenericPassword(service: String, account: String?, interactive: Bool) throws -> Data? {
        try state.withLock { s throws -> Data? in
            s.reads.append(Read(service: service, account: account, interactive: interactive))
            if interactive, let e = s.interactiveError { throw e }
            if !interactive, let e = s.nonInteractiveError { throw e }
            if let account { return s.items["\(service)|\(account)"] }
            return s.items.first { $0.key.hasPrefix("\(service)|") }?.value
        }
    }

    func writeGenericPassword(_ data: Data, service: String, account: String) throws {
        state.withLock { $0.items["\(service)|\(account)"] = data }
    }

    func deleteGenericPassword(service: String, account: String) throws {
        state.withLock { _ = $0.items.removeValue(forKey: "\(service)|\(account)") }
    }
}

// MARK: - Files

/// A unique temporary directory, removed on deinit.
final class TempDir: Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appending(path: "ClawdUsageTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ relative: String) -> URL {
        url.appending(path: relative, directoryHint: .notDirectory)
    }

    @discardableResult
    func write(_ relative: String, _ text: String) throws -> URL {
        let target = file(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target)
        return target
    }

    func append(_ relative: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: file(relative))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }
}

enum Fixtures {
    static func url(_ name: String) -> URL {
        Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: url(name))
    }

    static func text(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }
}

// MARK: - Dates

enum TestDates {
    /// Parses an ISO-8601 string (test helper; crashes on bad input).
    static func iso(_ s: String) -> Date {
        ISODates.parse(s)!
    }

    static func calendar(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }
}

extension Decimal {
    /// Exact decimal from a string literal.
    static func d(_ s: String) -> Decimal { Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))! }
}

/// Builds a synthetic Claude Code assistant log line.
func claudeLine(
    id: String,
    requestId: String? = "req_1",
    session: String = "sess-1",
    model: String = "claude-sonnet-4-6",
    timestamp: String,
    input: Int = 10,
    output: Int = 20,
    cacheCreation: Int = 0,
    cache5m: Int? = nil,
    cache1h: Int? = nil,
    cacheRead: Int = 0,
    speed: String? = nil,
    geo: String? = nil,
    webSearches: Int? = nil,
    text: String = "synthetic text"
) -> String {
    var usage = "\"input_tokens\":\(input),\"output_tokens\":\(output),\"cache_creation_input_tokens\":\(cacheCreation),\"cache_read_input_tokens\":\(cacheRead)"
    if cache5m != nil || cache1h != nil {
        usage += ",\"cache_creation\":{\"ephemeral_5m_input_tokens\":\(cache5m ?? 0),\"ephemeral_1h_input_tokens\":\(cache1h ?? 0)}"
    }
    if let speed { usage += ",\"speed\":\"\(speed)\"" }
    if let geo { usage += ",\"inference_geo\":\"\(geo)\"" }
    if let webSearches { usage += ",\"server_tool_use\":{\"web_search_requests\":\(webSearches),\"web_fetch_requests\":0}" }
    let req = requestId.map { ",\"requestId\":\"\($0)\"" } ?? ""
    return "{\"parentUuid\":null,\"isSidechain\":false,\"type\":\"assistant\",\"uuid\":\"u-\(id)-\(output)\",\"timestamp\":\"\(timestamp)\",\"sessionId\":\"\(session)\"\(req),\"message\":{\"id\":\"\(id)\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"\(model)\",\"content\":[{\"type\":\"text\",\"text\":\"\(text)\"}],\"stop_reason\":null,\"usage\":{\(usage)}}}"
}

func userLine(timestamp: String) -> String {
    "{\"type\":\"user\",\"timestamp\":\"\(timestamp)\",\"sessionId\":\"sess-1\",\"message\":{\"role\":\"user\",\"content\":\"what does the assistant usage look like\"}}"
}
