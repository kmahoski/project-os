import Foundation

struct Account: Equatable, Sendable {
    let id: UUID
    let email: String
}

protocol ProjectAPI: Sendable {
    var endpoint: URL { get }
    func restore() async throws -> Account?
    func login(email: String, password: String) async throws -> Account
    func logout() async throws
    func watchSignOut(_ handler: @escaping @Sendable () async -> Void) async
    func projects(_ filters: FilterSet, sort: String, descending: Bool, offset: Int, limit: Int) async throws
        -> ProjectPage
    func options() async throws -> WorkspaceOptions
    func queue() async throws -> [QueueItem]
    func detail(_ id: UUID) async throws -> Detail?
    func prompt(_ id: UUID) async throws -> PromptVersion
    func write(_ change: Change) async throws -> UUID
    func writeConfirmed(_ change: Change) async throws -> Bool
    func previewWorkspace(_ document: String, owner: UUID) async throws -> RecoveryPreview
    func importWorkspace(_ change: WorkspaceImport) async throws
    func describe(_ error: Error) -> String
    func isConflict(_ error: Error) -> Bool
}
