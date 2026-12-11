import Foundation
import LocalAuthentication
import Security

/// Errors from a `KeychainClient`. "Item not found" is not an error: reads return nil.
public enum KeychainError: Error, Sendable, Equatable {
    /// macOS would have to show a prompt, but the read was non-interactive.
    case interactionRequired
    /// The user cancelled or denied the macOS prompt.
    case userCanceled
    case unexpected(OSStatus)

    func asUsageError(interactive: Bool) -> UsageError {
        switch self {
        case .interactionRequired: return .keychainApprovalNeeded
        case .userCanceled: return .keychainDenied
        case .unexpected: return interactive ? .keychainDenied : .keychainApprovalNeeded
        }
    }
}

/// Generic-password Keychain access. Implementations must never log secrets.
public protocol KeychainClient: Sendable {
    /// Reads a generic password. `account == nil` matches by service only.
    /// Returns nil when no item exists. With `interactive == false` the call never shows UI and
    /// throws `KeychainError.interactionRequired` when macOS would have to ask.
    func readGenericPassword(service: String, account: String?, interactive: Bool) throws -> Data?
    func writeGenericPassword(_ data: Data, service: String, account: String) throws
    /// Deleting a missing item is not an error.
    func deleteGenericPassword(service: String, account: String) throws
}

/// `KeychainClient` backed by the Security framework (login keychain).
public struct SecurityKeychain: KeychainClient {
    public init() {}

    public func readGenericPassword(service: String, account: String?, interactive: Bool) throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            // `kSecUseAuthenticationUI` / `kSecUseAuthenticationUIFail` are deprecated but are still what
            // makes the file-based (login) keychain fail fast instead of showing its ACL prompt.
            // Their raw values are used to keep the build free of deprecation warnings.
            query[LegacyKeychainKeys.useAuthenticationUI] = LegacyKeychainKeys.useAuthenticationUIFail
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed:
            throw interactive ? KeychainError.userCanceled : KeychainError.interactionRequired
        case errSecAuthFailed:
            throw interactive ? KeychainError.userCanceled : KeychainError.interactionRequired
        case errSecUserCanceled:
            throw KeychainError.userCanceled
        default:
            throw KeychainError.unexpected(status)
        }
    }

    public func writeGenericPassword(_ data: Data, service: String, account: String) throws {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(match as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = match
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Clawd (\(account))"
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        switch status {
        case errSecSuccess: return
        case errSecUserCanceled, errSecAuthFailed: throw KeychainError.userCanceled
        default: throw KeychainError.unexpected(status)
        }
    }

    public func deleteGenericPassword(service: String, account: String) throws {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(match as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound: return
        case errSecUserCanceled, errSecAuthFailed: throw KeychainError.userCanceled
        default: throw KeychainError.unexpected(status)
        }
    }
}

/// Raw values of deprecated Security constants (verified: `kSecUseAuthenticationUI` == "u_AuthUI",
/// `kSecUseAuthenticationUIFail` == "u_AuthUIF").
enum LegacyKeychainKeys {
    static let useAuthenticationUI = "u_AuthUI"
    static let useAuthenticationUIFail = "u_AuthUIF"
}
