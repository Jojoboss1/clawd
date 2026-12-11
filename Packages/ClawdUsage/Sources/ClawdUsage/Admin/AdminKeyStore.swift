import Foundation

/// Stores the user's Admin API keys in Clawd's own Keychain items
/// (generic password, service `app.clawd.desktop.admin-keys`, account = vendor).
public struct AdminKeyStore: Sendable {
    public enum Vendor: String, Sendable, CaseIterable {
        case anthropic, openai

        /// Expected key prefix ("sk-ant-admin" / "sk-admin-").
        public var expectedPrefix: String {
            switch self {
            case .anthropic: "sk-ant-admin"
            case .openai: "sk-admin-"
            }
        }
    }

    public let service: String
    private let keychain: any KeychainClient

    public init(keychain: any KeychainClient = SecurityKeychain(), service: String = "app.clawd.desktop.admin-keys") {
        self.keychain = keychain
        self.service = service
    }

    /// The stored key, or nil. Non-interactive: throws `UsageError.keychainApprovalNeeded` if macOS
    /// would have to ask (e.g. after the app's signature changed).
    public func key(for vendor: Vendor) throws -> String? {
        try key(for: vendor, interactive: false)
    }

    public func key(for vendor: Vendor, interactive: Bool) throws -> String? {
        do {
            guard let data = try keychain.readGenericPassword(service: service, account: vendor.rawValue, interactive: interactive),
                  let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty
            else { return nil }
            return key
        } catch let error as KeychainError {
            throw error.asUsageError(interactive: interactive)
        } catch {
            throw UsageError.wrap(error)
        }
    }

    /// Saves (or replaces) a key. Surrounding whitespace is trimmed; an empty key removes it.
    public func setKey(_ key: String, for vendor: Vendor) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try removeKey(for: vendor)
            return
        }
        do {
            try keychain.writeGenericPassword(Data(trimmed.utf8), service: service, account: vendor.rawValue)
        } catch let error as KeychainError {
            throw error.asUsageError(interactive: true)
        } catch {
            throw UsageError.wrap(error)
        }
    }

    public func removeKey(for vendor: Vendor) throws {
        do {
            try keychain.deleteGenericPassword(service: service, account: vendor.rawValue)
        } catch let error as KeychainError {
            throw error.asUsageError(interactive: true)
        } catch {
            throw UsageError.wrap(error)
        }
    }

    /// True if `key` has the vendor's admin-key prefix.
    public static func looksLikeAdminKey(_ key: String, for vendor: Vendor) -> Bool {
        key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(vendor.expectedPrefix)
    }

    private static let knownPrefixes = ["sk-ant-admin01-", "sk-ant-api03-", "sk-admin-", "sk-proj-", "sk-svcacct-", "sk-"]

    /// Safe display form: "sk-ant-admin01-••••abcd" (known prefix, bullets, last 4 characters).
    public static func masked(_ key: String) -> String {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let bullets = "••••"
        guard k.count > 8 else { return bullets }
        let last4 = String(k.suffix(4))
        if let prefix = knownPrefixes.first(where: { k.hasPrefix($0) && k.count >= $0.count + 8 }) {
            return prefix + bullets + last4
        }
        // Unknown format: keep a short leading segment that ends in "-", if any.
        let head = k.prefix(min(12, k.count - 8))
        let prefix = head.lastIndex(of: "-").map { String(head[...$0]) } ?? ""
        return prefix + bullets + last4
    }
}
