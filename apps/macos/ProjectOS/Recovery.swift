import Darwin
import SwiftUI
import UniformTypeIdentifiers

struct RecoveryPreview: Decodable, Sendable {
    let confirmation: String
    let exported_at: String
    let projects: Int
    let archived: Int
    let notes: Int
    let prompt_versions: Int
    let links: Int
    let repositories: Int
    let releases: Int
    let saved_filters: Int

    var valid: Bool {
        confirmation.utf8.count == 64 && confirmation.allSatisfy(\.isHexDigit) &&
            Day.event(exported_at) != nil && archived <= projects &&
            [projects, archived, notes, prompt_versions, links, repositories, releases, saved_filters]
            .allSatisfy { $0 >= 0 } && (projects > 0 || saved_filters > 0)
    }
}

struct WorkspaceImport: Encodable, Sendable {
    let p_document: String
    let p_confirmation: String
    let p_request_id: UUID
}

enum RecoveryError: Error, LocalizedError {
    case file, invalid, occupied, account, migration, check, uncertain

    var errorDescription: String? {
        switch self {
        case .file: "Choose a complete version 1 JSON export up to 8 MiB."
        case .invalid: "Invalid records, broken references or possible credentials. Review the file privately."
        case .occupied: "Recovery requires an empty workspace. Check archived projects and saved views."
        case .account: "Check the signed-in account before reviewing this file."
        case .migration: "Apply database migration 009 before recovering a workspace."
        case .check: "Couldn’t check this file. Check your connection and try again."
        case .uncertain: "Couldn’t confirm recovery. Retry this request safely or close and refresh your workspace."
        }
    }
}

enum RecoveryFile {
    static let limit = 8 * 1024 * 1024

    private static func containsCredential(_ value: Any, depth: Int = 0) -> Bool {
        // Version 1 contains at most five levels including saved filter lists.
        guard depth <= 6 else { return true }
        if let text = value as? String {
            return Handoff.containsCredential(.text(text))
        }
        if let list = value as? [Any] {
            return list.contains { containsCredential($0, depth: depth + 1) }
        }
        if let object = value as? [String: Any] {
            return object.values.contains { containsCredential($0, depth: depth + 1) }
        }
        return false
    }

    // Keep file access local to the selected document. The original JSON,
    // including any duplicate keys, must reach the database unchanged.
    static func read(_ url: URL) throws -> String {
        guard url.isFileURL else { throw RecoveryError.file }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        // URL resource values can still describe a previous file at this path.
        // Check the opened file itself. A pipe must never stall the picker.
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NONBLOCK) } ?? -1
        }
        guard descriptor >= 0 else { throw RecoveryError.file }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= limit else { throw RecoveryError.file }
        let size = Int(info.st_size)
        var bytes = Data()
        while bytes.count <= limit, let next = try handle.read(upToCount: limit + 1 - bytes.count),
              !next.isEmpty
        {
            bytes.append(next)
        }
        guard bytes.count == size, let text = String(data: bytes, encoding: .utf8),
              let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let number = root["schema_version"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), number == 1, root["exported_at"] is String,
              root.count == 9,
              ["projects", "notes", "prompt_versions", "links", "repositories", "releases", "saved_filters"]
              .allSatisfy({ root[$0] is [Any] }) else { throw RecoveryError.file }
        if containsCredential(root) {
            throw RecoveryError.invalid
        }
        return text
    }
}

struct RecoverySheet: View {
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    let restored: () -> Void
    @State private var selecting = false
    @State private var file: URL?
    @State private var problem: RecoveryError?
    @State private var review: (RecoveryPreview, WorkspaceImport)?
    @State private var task: Task<Void, Never>?

    private var occupied: Bool {
        // A lost reply can leave a committed import visible on refresh. Keep
        // the original request available to confirm it without writing twice.
        review == nil && (model.options.active > 0 || model.options.archived > 0 ||
            !model.options.saved_filters.isEmpty || problem == .occupied)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Recover Workspace").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            LabeledContent("Destination", value: account.email)
            Divider()
            if occupied {
                Text(RecoveryError.occupied.localizedDescription)
                Text("Existing work stays unchanged.").foregroundStyle(.secondary)
            } else {
                if let (preview, _) = review {
                    RecoverySummary(preview: preview)
                } else {
                    Text("Choose a JSON export up to 8 MiB. This workspace must have no projects or saved views.")
                    HStack {
                        Button("Choose File…") { selecting = true }.disabled(task != nil)
                        Text(file?.lastPathComponent ?? "No file selected")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    Text(
                        "Preview sends the file, including private notes, links and prompts, to your connected database for validation. No records are saved until you confirm."
                    )
                }
                if let problem {
                    Text(problem.localizedDescription).foregroundStyle(.red)
                }
            }
            Divider()
            HStack {
                if task != nil {
                    ProgressView().controlSize(.small).accessibilityLabel(review == nil ? "Checking" : "Restoring")
                }
                Spacer()
                Button(occupied ? "Done" : (problem == .uncertain ? "Close Review" : "Cancel")) {
                    task?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction).disabled(task != nil && review != nil)
                if !occupied {
                    Button(actionTitle) { run() }
                        .buttonStyle(.borderedProminent)
                        .disabled(task != nil || file == nil)
                }
            }
        }
        .padding(22).frame(width: 458).fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(task != nil && review != nil)
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.json]) { result in
            switch result {
            case let .success(selected):
                file = selected
                problem = nil
            case .failure:
                file = nil
                problem = .file
            }
        }
        .onChange(of: model.account?.id) { _, id in
            if id != account.id {
                task?.cancel()
                dismiss()
            }
        }
        .onDisappear { task?.cancel() }
    }

    private var actionTitle: String {
        if review == nil {
            return "Preview Import"
        }
        return problem == .uncertain ? "Retry Recovery" : "Restore Workspace"
    }

    private func run() {
        guard task == nil, let api = model.api, model.account?.id == account.id, let file else { return }
        problem = nil
        task = Task {
            defer { task = nil }
            do {
                if let (_, change) = review {
                    try await api.importWorkspace(change)
                    guard !Task.isCancelled, model.account?.id == account.id else { return }
                    await model.refresh(manual: true)
                    guard !Task.isCancelled, model.account?.id == account.id else { return }
                    restored()
                    dismiss()
                } else {
                    let text = try await Task.detached(priority: .userInitiated) {
                        do { return try RecoveryFile.read(file) }
                        catch { throw error as? RecoveryError ?? RecoveryError.file }
                    }.value
                    guard !Task.isCancelled, model.account?.id == account.id else { return }
                    let result = try await api.previewWorkspace(text, owner: account.id)
                    guard !Task.isCancelled, model.account?.id == account.id else { return }
                    review = (result, WorkspaceImport(p_document: text, p_confirmation: result.confirmation,
                                                      p_request_id: UUID()))
                }
            } catch {
                guard !Task.isCancelled, model.account?.id == account.id else { return }
                let failure = error as? RecoveryError ?? (review == nil ? .check : .uncertain)
                if failure != .uncertain {
                    review = nil
                }
                problem = failure
            }
        }
    }
}

struct RecoverySummary: View {
    let preview: RecoveryPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review the import").font(.headline).accessibilityAddTraits(.isHeader)
            if let date = Day.event(preview.exported_at) {
                Text("Exported " + date.formatted()).foregroundStyle(.secondary)
            }
            VStack(spacing: 7) {
                count("Projects", preview.projects)
                count("Archived projects included", preview.archived)
                count("Notes", preview.notes)
                count("Prompt versions", preview.prompt_versions)
                count("Links", preview.links)
                count("Repositories", preview.repositories)
                count("Releases", preview.releases)
                count("Saved views", preview.saved_filters)
            }
            Text(
                "Restoring creates new records in this account. Link folders again on this Mac. You can’t undo this import."
            )
        }
    }

    private func count(_ title: String, _ value: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(String(value)).fontWeight(.medium).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
