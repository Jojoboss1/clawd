import Foundation

/// The only error type providers throw.
public enum UsageError: Error, Sendable, Codable, Equatable {
    case notConfigured
    case keychainApprovalNeeded
    case keychainDenied
    case tokenExpired(hint: String)
    case unauthorized
    case missingScope
    case rateLimited(retryAfter: Double?)
    case endpointChanged(status: Int)
    case network(String)
    case decoding(String)
    case noData
    case organizationRequired
    /// Setting a source up failed; the text says why.
    case setupFailed(String)

    /// Short, friendly sentence for the UI. Never contains secrets.
    public var message: String {
        switch self {
        case .notConfigured:
            return "Not set up yet."
        case .keychainApprovalNeeded:
            return "Clawd needs your OK to read the login from Keychain."
        case .keychainDenied:
            return "Keychain access was denied."
        case .tokenExpired(let hint):
            return hint.isEmpty ? "Your login has expired." : hint
        case .unauthorized:
            return "The login or key was rejected."
        case .missingScope:
            return "This login or key isn't allowed to read usage."
        case .rateLimited(let retryAfter):
            if let retryAfter, retryAfter > 0 {
                let minutes = Int((retryAfter / 60).rounded(.up))
                return minutes <= 1 ? "Rate limited. Retrying in a minute." : "Rate limited. Retrying in \(minutes) min."
            }
            return "Rate limited. Retrying soon."
        case .endpointChanged(let status):
            return "The usage service changed (HTTP \(status)). An update may be needed."
        case .network(let detail):
            return detail.isEmpty ? "Network problem." : "Network problem: \(detail)"
        case .decoding:
            return "Got an unexpected response."
        case .noData:
            return "No usage data yet."
        case .organizationRequired:
            return "Spend reports need an Admin API key from an organization."
        case .setupFailed(let reason):
            return reason
        }
    }

    /// Something the user has to fix in setup (vs. a transient failure).
    public var isSetupIssue: Bool {
        switch self {
        case .notConfigured, .keychainApprovalNeeded, .keychainDenied, .organizationRequired, .setupFailed:
            return true
        default:
            return false
        }
    }
}

extension UsageError {
    /// Maps any error into a `UsageError` (providers must only throw `UsageError`).
    static func wrap(_ error: any Error) -> UsageError {
        if let e = error as? UsageError { return e }
        if let e = error as? KeychainError { return e.asUsageError(interactive: false) }
        if let e = error as? URLError { return .network(Self.describe(e)) }
        if error is CancellationError { return .network("Cancelled.") }
        if error is DecodingError { return .decoding("Malformed JSON.") }
        return .network("Unexpected error.")
    }

    static func describe(_ e: URLError) -> String {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return "You're offline."
        case .timedOut: return "The request timed out."
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return "Can't reach the server."
        case .cancelled: return "Cancelled."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return "Secure connection failed."
        default: return "Error \(e.code.rawValue)."
        }
    }
}
