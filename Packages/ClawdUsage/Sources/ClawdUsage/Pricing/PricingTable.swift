import Foundation

/// USD-per-million-token prices, matched by longest model-id prefix.
public struct PricingTable: Sendable, Equatable {
    /// Higher rates once a single request's prompt (input + cache) exceeds `thresholdTokens`.
    public struct LongContextTier: Sendable, Codable, Equatable {
        public var thresholdTokens: Int
        public var input: Decimal
        public var output: Decimal

        public init(thresholdTokens: Int, input: Decimal, output: Decimal) {
            self.thresholdTokens = thresholdTokens
            self.input = input
            self.output = output
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            thresholdTokens = try c.decode(Int.self, forKey: .thresholdTokens)
            input = try c.decode(FlexibleDecimal.self, forKey: .input).value
            output = try c.decode(FlexibleDecimal.self, forKey: .output).value
        }
    }

    public struct Entry: Sendable, Codable, Equatable {
        public var prefix: String
        /// USD per million input tokens.
        public var input: Decimal
        /// USD per million output tokens.
        public var output: Decimal
        /// Cache-read price as a multiple of the input price.
        public var cacheReadMultiplier: Decimal
        public var fastInput: Decimal?
        public var fastOutput: Decimal?
        public var longContext: LongContextTier?

        public init(
            prefix: String,
            input: Decimal,
            output: Decimal,
            cacheReadMultiplier: Decimal,
            fastInput: Decimal? = nil,
            fastOutput: Decimal? = nil,
            longContext: LongContextTier? = nil
        ) {
            self.prefix = prefix
            self.input = input
            self.output = output
            self.cacheReadMultiplier = cacheReadMultiplier
            self.fastInput = fastInput
            self.fastOutput = fastOutput
            self.longContext = longContext
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            prefix = try c.decode(String.self, forKey: .prefix).lowercased()
            input = try c.decode(FlexibleDecimal.self, forKey: .input).value
            output = try c.decode(FlexibleDecimal.self, forKey: .output).value
            cacheReadMultiplier = try c.decodeIfPresent(FlexibleDecimal.self, forKey: .cacheReadMultiplier)?.value
                ?? Decimal(1) / 10
            fastInput = try c.decodeIfPresent(FlexibleDecimal.self, forKey: .fastInput)?.value
            fastOutput = try c.decodeIfPresent(FlexibleDecimal.self, forKey: .fastOutput)?.value
            longContext = try c.decodeIfPresent(LongContextTier.self, forKey: .longContext)
        }
    }

    /// Sorted longest prefix first.
    public private(set) var entries: [Entry]

    public init(entries: [Entry]) {
        var byPrefix: [String: Entry] = [:]
        for e in entries { byPrefix[e.prefix.lowercased()] = e }
        self.entries = byPrefix.values.sorted {
            $0.prefix.count != $1.prefix.count ? $0.prefix.count > $1.prefix.count : $0.prefix < $1.prefix
        }
    }

    /// The bundled `Pricing.json`.
    public static let bundled: PricingTable = {
        guard let url = Bundle.module.url(forResource: "Pricing", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? decodeEntries(data)
        else { return PricingTable(entries: []) }
        return PricingTable(entries: entries)
    }()

    /// Bundled prices, overridden per entry (same `prefix`) or extended by the file at `overrideURL`
    /// if it exists and parses. The file uses the same format as the bundled `Pricing.json`
    /// (`{"models":[...]}`) or is a bare array of entries.
    public static func load(overrideURL: URL?) -> PricingTable {
        var table = bundled
        if let overrideURL, let data = try? Data(contentsOf: overrideURL), let extra = try? decodeEntries(data) {
            table = table.merging(extra)
        }
        return table
    }

    /// Returns a table where `overrides` replace entries with the same prefix.
    public func merging(_ overrides: [Entry]) -> PricingTable {
        PricingTable(entries: entries + overrides)
    }

    static func decodeEntries(_ data: Data) throws -> [Entry] {
        struct File: Decodable { var models: [Entry] }
        let decoder = JSONDecoder()
        if let file = try? decoder.decode(File.self, from: data) { return file.models }
        return try decoder.decode([Entry].self, from: data)
    }

    /// Longest-prefix match. Dated or suffixed ids match their base (`claude-haiku-4-5-20251001` →
    /// `claude-haiku-4-5`), but a different version never does (`claude-opus-4-9` ≠ `claude-opus-4`).
    /// Unknown models return nil — prices are never guessed.
    public func entry(for model: String) -> Entry? {
        let id = Self.normalize(model)
        return entries.first { Self.matches(id, prefix: $0.prefix) }
    }

    static func normalize(_ model: String) -> String {
        var id = model.lowercased().trimmingCharacters(in: .whitespaces)
        // Provider-qualified ids: "us.anthropic.claude-...", "anthropic/claude-...".
        if let r = id.range(of: "claude-"), r.lowerBound != id.startIndex {
            id = String(id[r.lowerBound...])
        }
        return id
    }

    static func matches(_ id: String, prefix: String) -> Bool {
        guard id.hasPrefix(prefix) else { return false }
        let rest = id.dropFirst(prefix.count)
        guard let first = rest.first else { return true }
        switch first {
        case "-":
            // Next component: 1–2 digits means another version ("-9", "-5"), not a date/variant suffix.
            let component = rest.dropFirst().prefix { $0 != "-" && $0 != "@" && $0 != "[" && $0 != ":" }
            let isShortNumber = !component.isEmpty && component.count <= 2 && component.allSatisfy(\.isASCIIDigit)
            return !isShortNumber
        case "@", "[", ":", "_", " ", "/":
            return true
        default:
            return false
        }
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// Decodes a Decimal from a JSON number (via its shortest representation, so 0.1 is exact) or string.
struct FlexibleDecimal: Decodable {
    var value: Decimal

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self), let d = DecimalParsing.parse(s) {
            value = d
        } else if let n = try? c.decode(Double.self), let d = DecimalParsing.fromDouble(n) {
            value = d
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Expected a decimal number")
        }
    }
}
