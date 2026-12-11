import Foundation

/// Tolerant JSON tree used for partly-undocumented API responses: every lookup is optional,
/// unknown keys are ignored, numbers and numeric strings are interchangeable.
enum JSONValue: Sendable, Equatable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let d = try? c.decode(Double.self) { self = .number(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: JSONValue].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    static func decode(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// First present, non-null value among `keys` (supports snake_case/camelCase aliases).
    subscript(_ keys: String...) -> JSONValue? {
        guard case .object(let o) = self else { return nil }
        for key in keys {
            if let v = o[key], v != .null { return v }
        }
        return nil
    }

    /// Array-of-keys variant of the alias subscript.
    func value(_ keys: [String]) -> JSONValue? {
        guard case .object(let o) = self else { return nil }
        for key in keys {
            if let v = o[key], v != .null { return v }
        }
        return nil
    }

    var object: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    var array: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let d): return DecimalParsing.shortestString(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var double: Double? {
        switch self {
        case .number(let d): return d
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    var int: Int? {
        guard let d = double, d.isFinite, abs(d) < 9.0e15 else { return nil }
        return Int(d.rounded())
    }

    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let d): return d != 0
        case .string(let s):
            switch s.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        default: return nil
        }
    }

    /// Exact decimal: numeric strings are parsed verbatim, numbers via their shortest representation.
    var decimal: Decimal? {
        switch self {
        case .string(let s): return DecimalParsing.parse(s)
        case .number(let d): return DecimalParsing.fromDouble(d)
        default: return nil
        }
    }

    /// ISO-8601 string or unix timestamp (seconds, or milliseconds if very large).
    var date: Date? {
        switch self {
        case .string(let s):
            if let d = ISODates.parse(s) { return d }
            if let n = Double(s) { return ISODates.fromUnix(n) }
            return nil
        case .number(let n):
            return ISODates.fromUnix(n)
        default:
            return nil
        }
    }
}

enum DecimalParsing {
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func parse(_ s: String) -> Decimal? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return Decimal(string: t, locale: posix)
    }

    /// 0.1 -> exactly 0.1 (not 0.1000000000000000055...).
    static func fromDouble(_ d: Double) -> Decimal? {
        guard d.isFinite else { return nil }
        return Decimal(string: shortestString(d), locale: posix)
    }

    static func shortestString(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        return "\(d)"
    }
}
