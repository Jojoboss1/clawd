import Foundation

/// A source of usage data. Implementations throw `UsageError` only.
public protocol UsageProvider: Sendable {
    var id: ProviderID { get }
    func fetch() async throws -> Snapshot
}
