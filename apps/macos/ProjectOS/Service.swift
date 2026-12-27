import Foundation
import Supabase

struct Configuration: Sendable {
    let url: URL
    let key: String

    static var current: Self? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SupabaseURL") as? String,
              let url = URL(string: raw), let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let key = Bundle.main.object(forInfoDictionaryKey: "SupabasePublishableKey") as? String,
              key.hasPrefix("sb_publishable_"), !key.contains("replace_me") else { return nil }
        #if DEBUG
            guard ["localhost", "127.0.0.1", "[::1]"].contains(host), url.scheme == "http" else { return nil }
        #else
            guard url.scheme == "https", !host.isEmpty else { return nil }
        #endif
        return Self(url: url, key: key)
    }
}

struct Service: ProjectAPI {
    let endpoint: URL
    let client: SupabaseClient

    init(_ config: Configuration, namespace: String = "desktop") {
        endpoint = config.url
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        let bundle = Bundle.main.bundleIdentifier ?? "io.github.kmahoski.ProjectOS"
        let keychain = KeychainLocalStorage(service: bundle + "." + namespace)
        client = SupabaseClient(supabaseURL: config.url, supabaseKey: config.key, options: .init(
            auth: .init(storage: keychain, storageKey: "session." + config.url.absoluteString,
                        emitLocalSessionAsInitialSession: false),
            global: .init(session: URLSession(configuration: configuration))
        ))
    }

    func restore() async throws -> Account? {
        guard client.auth.currentSession != nil else { return nil }
        _ = try await client.auth.session
        let user = try await client.auth.user()
        return Account(id: user.id, email: user.email ?? "")
    }

    func login(email: String, password: String) async throws -> Account {
        let session = try await client.auth.signIn(email: email, password: password)
        return Account(id: session.user.id, email: session.user.email ?? email)
    }

    func logout() async throws {
        try await client.auth.signOut(scope: .local)
    }

    func projects(_ filters: FilterSet, sort: String = "activity", descending: Bool = true,
                  offset: Int = 0, limit: Int = 40) async throws -> ProjectPage
    {
        struct Search: Encodable {
            let p_filters: FilterSet
            let p_sort: String
            let p_desc: Bool
            let p_offset, p_limit: Int
        }
        let search = Search(
            p_filters: filters.forSearch(),
            p_sort: sort,
            p_desc: descending,
            p_offset: offset,
            p_limit: limit
        )
        return try await client.rpc("search_projects", params: search).execute().value
    }

    func options() async throws -> WorkspaceOptions {
        try await client.rpc("workspace_options").execute().value
    }

    func queue() async throws -> [QueueItem] {
        try await client.rpc("release_queue").execute().value
    }

    func detail(_ id: UUID) async throws -> Detail? {
        try await client.rpc("project_detail", params: ["p_id": id]).execute().value
    }

    func prompt(_ id: UUID) async throws -> PromptVersion {
        try await client.from("prompt_versions").select().eq("id", value: id).single().execute().value
    }

    @discardableResult
    func write(_ change: Change) async throws -> UUID {
        try await client.rpc("write_record", params: change).execute().value
    }

    func writeConfirmed(_ change: Change) async throws -> Bool {
        try await client.rpc("write_confirmed", params: [
            "p_id": change.id, "p_request_id": change.requestID
        ]).execute().value
    }

    func previewWorkspace(_ document: String, owner: UUID) async throws -> RecoveryPreview {
        do {
            let value: RecoveryPreview = try await client.rpc("preview_workspace_import", params: [
                "p_document": document, "p_owner": owner.uuidString
            ]).execute().value
            guard value.valid else { throw RecoveryError.check }
            return value
        } catch {
            throw recoveryError(error, fallback: .check)
        }
    }

    func importWorkspace(_ change: WorkspaceImport) async throws {
        do {
            let saved: Bool = try await client.rpc("import_workspace", params: change).execute().value
            guard saved else { throw RecoveryError.uncertain }
        } catch {
            throw recoveryError(error, fallback: .uncertain)
        }
    }

    private func recoveryError(_ error: Error, fallback: RecoveryError) -> RecoveryError {
        switch (error as? PostgrestError)?.code {
        case "PT409": .occupied
        case "PT422": .invalid
        case "42501", "PGRST301": .account
        case "PGRST202": .migration
        default: fallback
        }
    }

    func watchSignOut(_ handler: @escaping @Sendable () async -> Void) async {
        for await (event, _) in client.auth.authStateChanges {
            if Task.isCancelled {
                return
            }
            if event == .signedOut {
                await handler()
            }
        }
    }

    func isConflict(_ error: Error) -> Bool {
        guard let code = (error as? PostgrestError)?.code else { return false }
        return code == "PT409" || code == "23503"
    }

    func describe(_ error: Error) -> String {
        if let code = (error as? PostgrestError)?.code {
            switch code {
            case "PT409": return "This record changed elsewhere. Review the current version before saving."
            case "PT404": return "This project is no longer available."
            case "PT422": return "This looks like an API key or credential. Remove it before saving."
            case "23503": return "Check linked records. Unlink releases before removing a repository."
            case "23505": return "That record already exists. Check the name or refresh."
            case "23514", "23502", "22023": return "Check the fields, dates and web addresses."
            case "42501", "PGRST301": return "Check your session and sign in again."
            default: break
            }
        }
        if error is DecodingError {
            return "Unexpected server response. Check database migrations."
        }
        return "Couldn’t reach your workspace. Check the connection and retry."
    }
}
