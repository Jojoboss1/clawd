import Foundation

/// Minimal HTTP abstraction so providers can be tested with a mock.
public protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `HTTPClient` backed by an ephemeral `URLSession` (no cache, no cookies, 20 s timeout).
public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(timeout: TimeInterval = 20) {
        session = timeout == 20 ? Self.shared : Self.makeSession(timeout: timeout)
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private static let shared = makeSession(timeout: 20)

    private static func makeSession(timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }
}

/// Shared request helpers.
enum HTTP {
    static let userAgent = "Clawd/1.0"

    /// Performs a request and maps transport errors into `UsageError.network`.
    static func send(_ request: URLRequest, using client: any HTTPClient) async throws(UsageError) -> (Data, HTTPURLResponse) {
        do {
            return try await client.data(for: request)
        } catch {
            throw UsageError.wrap(error)
        }
    }

    /// Default status mapping: 401 unauthorized, 403 missingScope, 429 rateLimited, other 4xx endpointChanged, 5xx network.
    static func check(_ response: HTTPURLResponse) throws(UsageError) {
        let status = response.statusCode
        switch status {
        case 200..<300: return
        case 401: throw .unauthorized
        case 403: throw .missingScope
        case 429: throw .rateLimited(retryAfter: retryAfter(response))
        case 400..<500: throw .endpointChanged(status: status)
        default: throw .network("Server error (HTTP \(status)).")
        }
    }

    /// Parses `Retry-After` as seconds or an HTTP date.
    static func retryAfter(_ response: HTTPURLResponse, now: Date = Date()) -> Double? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces),
              !raw.isEmpty else { return nil }
        if let seconds = Double(raw) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: raw) { return max(0, date.timeIntervalSince(now)) }
        return nil
    }

    /// Builds a URL with strictly percent-encoded query items (everything but RFC 3986 unreserved
    /// characters is encoded, so cursors containing `+`/`=` survive).
    static func url(_ base: String, query: [(String, String)]) -> URL {
        let encodedQuery = query.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        let joined = encodedQuery.isEmpty ? base : "\(base)?\(encodedQuery)"
        guard let url = URL(string: joined) else { preconditionFailure("Invalid URL built from constant base") }
        return url
    }

    private static let unreserved: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return set
    }()

    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
    }

    /// Extracts an API error message (`{"error":{"message":...}}` or `{"message":...}`) for classification.
    static func errorMessage(_ data: Data) -> String? {
        guard let json = try? JSONValue.decode(data) else { return nil }
        return json["error"]?["message"]?.string ?? json["message"]?.string ?? json["error"]?.string
    }
}
