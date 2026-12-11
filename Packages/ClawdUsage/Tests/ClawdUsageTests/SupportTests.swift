import Foundation
import Testing
@testable import ClawdUsage

@Suite("Support utilities")
struct SupportTests {
    @Test(arguments: [
        ("2026-12-11T08:00:02.000Z", 1_796_976_002.0),
        ("2026-12-11T08:00:02.5Z", 1_796_976_002.5),
        ("2026-12-11T15:00:00.123456+00:00", 1_797_001_200.123456),
        ("2026-12-15T08:00:00+01:00", 1_797_318_000.0),
        ("2026-12-15T08:00:00-0130", 1_797_327_000.0),
        ("2026-12-11T12:00:00", 1_796_990_400.0),
        ("2026-12-11 12:00:00Z", 1_796_990_400.0),
        ("2024-02-29T00:00:00Z", 1_709_164_800.0),
    ])
    func isoParsing(input: String, epoch: Double) throws {
        let date = try #require(ISODates.parse(input))
        #expect(abs(date.timeIntervalSince1970 - epoch) < 0.000_01)
    }

    @Test(arguments: ["", "garbage", "2026-13-01T00:00:00Z", "2026-12-11T25:00:00Z", "2026-12-11T12:00:00Q", "2026-12-11T12:00:00.Z", "2026-12-11"])
    func isoRejectsInvalid(input: String) {
        #expect(ISODates.parse(input) == nil)
    }

    @Test func rfc3339Formatting() {
        #expect(ISODates.rfc3339(Date(timeIntervalSince1970: 1_796_990_400)) == "2026-12-11T12:00:00Z")
    }

    @Test func unixHeuristics() {
        #expect(ISODates.fromUnix(1_796_990_400)?.timeIntervalSince1970 == 1_796_990_400)
        #expect(ISODates.fromUnix(1_796_990_400_000)?.timeIntervalSince1970 == 1_796_990_400)
        #expect(ISODates.fromUnix(0) == nil)
    }

    @Test func forEachLineConsumesOnlyCompleteLines() throws {
        let temp = TempDir()
        let url = try temp.write("a.jsonl", "first\nsecond line\nthird-partial")
        var lines: [String] = []
        // Tiny chunks force lines to span chunk boundaries.
        let offset = try JSONLTail.forEachLine(in: url, from: 0, chunkSize: 4) { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(lines == ["first", "second line"])
        #expect(offset == 18)

        try temp.append("a.jsonl", "-done\nfourth\n")
        lines.removeAll()
        let next = try JSONLTail.forEachLine(in: url, from: offset, chunkSize: 5) { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(lines == ["third-partial-done", "fourth"])
        #expect(next == UInt64(try Data(contentsOf: url).count))
    }

    @Test func forEachLineReversedWalksFromTheEnd() throws {
        let temp = TempDir()
        let url = try temp.write("b.jsonl", "one\ntwo\nthree-is-long\nfour")
        var seen: [String] = []
        try JSONLTail.forEachLineReversed(in: url, chunkSize: 3) { line in
            seen.append(String(decoding: line, as: UTF8.self))
            return false
        }
        #expect(seen == ["four", "three-is-long", "two", "one"])

        var stoppedAt: String?
        try JSONLTail.forEachLineReversed(in: url, chunkSize: 64) { line in
            let s = String(decoding: line, as: UTF8.self)
            if s.hasPrefix("t") { stoppedAt = s; return true }
            return false
        }
        #expect(stoppedAt == "three-is-long")
    }

    @Test func jsonValueDecimalsAreExact() throws {
        let json = try JSONValue.decode(Data(#"{"a":0.06,"b":"41280.000000","c":1.2,"d":true,"e":null,"camelCase":3}"#.utf8))
        #expect(json["a"]?.decimal == .d("0.06"))
        #expect(json["b"]?.decimal == .d("41280"))
        #expect(json["c"]?.decimal == .d("1.2"))
        #expect(json["d"]?.bool == true)
        #expect(json["e"] == nil)
        #expect(json["snake_case", "camelCase"]?.int == 3)
    }

    @Test func queryEncodingIsStrictAndReversible() throws {
        let url = HTTP.url("https://example.test/v1/x", query: [("group_by[]", "model"), ("page", "ab+/c=="), ("t", "2026-12-11T00:00:00Z")])
        let s = url.absoluteString
        #expect(s.hasPrefix("https://example.test/v1/x?"))
        #expect(!s.contains("+"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["group_by[]", "page", "t"])
        #expect(items.map(\.value) == ["model", "ab+/c==", "2026-12-11T00:00:00Z"])
    }

    @Test func retryAfterParsing() {
        let url = URL(string: "https://example.test")!
        let seconds = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "120"])!
        #expect(HTTP.retryAfter(seconds) == 120)
        let now = Date(timeIntervalSince1970: 1_796_990_400) // Fri, 11 Dec 2026 12:00:00 GMT
        let dated = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "Fri, 11 Dec 2026 12:01:30 GMT"])!
        #expect(HTTP.retryAfter(dated, now: now) == 90)
        let none = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: [:])!
        #expect(HTTP.retryAfter(none) == nil)
    }

    /// Safe against the real Keychain: the item does not exist and the read is non-interactive,
    /// so no UI can appear. Verifies the non-interactive query is well-formed (no errSecParam).
    @Test func securityKeychainNonInteractiveReadOfMissingItem() throws {
        let service = "app.clawd.tests.missing-\(UUID().uuidString)"
        #expect(try SecurityKeychain().readGenericPassword(service: service, account: nil, interactive: false) == nil)
        #expect(try SecurityKeychain().readGenericPassword(service: service, account: "nobody", interactive: false) == nil)
    }

    @Test func jwtExpiryDecoding() {
        let token = makeJWT(["exp": 1_796_990_400, "https://api.openai.com/auth": ["chatgpt_account_id": "acct-synthetic"]])
        #expect(JWT.expiry(token) == Date(timeIntervalSince1970: 1_796_990_400))
        #expect(JWT.payload(token)?["https://api.openai.com/auth"]?["chatgpt_account_id"]?.string == "acct-synthetic")
        #expect(JWT.expiry("not-a-jwt") == nil)
    }
}

/// Unsigned synthetic JWT (base64url, no padding) for tests.
func makeJWT(_ claims: [String: Any]) -> String {
    func b64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    let header = b64url(Data(#"{"alg":"none","typ":"JWT"}"#.utf8))
    let payload = b64url(try! JSONSerialization.data(withJSONObject: claims))
    return "\(header).\(payload).sig"
}
