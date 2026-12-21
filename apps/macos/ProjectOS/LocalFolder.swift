import AppKit
import SwiftUI

struct FolderScope: Hashable, Sendable {
    let endpoint: URL
    let owner: UUID
    let project: UUID
    var key: String {
        "bookmark.v1.\(endpoint.absoluteString).\(owner.uuidString).\(project.uuidString)"
    }
}

@MainActor struct FolderAccess {
    let scope: FolderScope
    var defaults = UserDefaults.standard
    var isLinked: Bool {
        defaults.data(forKey: scope.key) != nil
    }

    enum Problem: Error, LocalizedError {
        case unavailable, editorMissing, unresolved, openFailed
        var errorDescription: String? {
            switch self {
            case .unavailable: "This folder is unavailable. Reconnect the drive or relink the folder."
            case .editorMissing: "Visual Studio Code isn’t installed. Reveal the folder in Finder instead."
            case .unresolved: "Folder access has expired. Select the folder again to relink it."
            case .openFailed: "VS Code couldn’t open this folder. Check access or reveal it in Finder."
            }
        }
    }

    func choose() async throws {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = isLinked ? "Relink" : "Link Folder"
        panel.message = "Choose a project folder on this Mac. Only access to the selected folder is remembered."
        guard await panel.begin() == .OK, let url = panel.url else { return }
        // NSOpenPanel already starts implicit security-scoped access.
        defer { url.stopAccessingSecurityScopedResource() }
        try remember(url)
    }

    func remember(_ url: URL) throws {
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw Problem.unavailable }
        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: scope.key)
    }

    func unlink() {
        defaults.removeObject(forKey: scope.key)
    }

    func withFolder<T: Sendable>(_ use: @MainActor (URL) async throws -> T) async throws -> T {
        guard let data = defaults.data(forKey: scope.key) else { throw Problem.unresolved }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ),
            url.isFileURL, url.startAccessingSecurityScopedResource() else { throw Problem.unresolved }
        defer { url.stopAccessingSecurityScopedResource() }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw Problem.unavailable }
        if stale {
            try remember(url)
        }
        return try await use(url)
    }

    func openEditor(findEditor: @MainActor () -> URL? = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
    }) async throws {
        try await withFolder { folder in
            guard let editor = findEditor() else { throw Problem.editorMissing }
            do {
                _ = try await NSWorkspace.shared.open([folder], withApplicationAt: editor, configuration: .init())
            } catch { throw Problem.openFailed }
        }
    }
}

struct LocalFolder: View {
    @Environment(Workspace.self) private var model
    let access: FolderAccess
    @State private var linked = false
    @State private var path: String?
    @State private var message: String?
    @State private var unlinking = false
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Local Folder", systemImage: "folder").font(.headline)
                Spacer()
                if linked {
                    Menu {
                        Button("Copy Path", systemImage: "doc.on.doc") {
                            run { try await access.withFolder { _ = model.copy($0.path, message: "Path copied") } }
                        }
                        Button("Relink…", systemImage: "link") { pick() }
                        Button("Unlink", systemImage: "link.badge.minus", role: .destructive) { unlinking = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Folder Actions")
                } else {
                    Button("Link Folder…") { pick() }
                }
            }
            if let path {
                Text(verbatim: path).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).help(path)
                ViewThatFits(in: .horizontal) {
                    HStack { actions }
                    VStack(alignment: .leading) { actions }
                }
            } else if !linked {
                Text("Link a folder on this Mac for quick access.").foregroundStyle(.secondary)
            }
            if let message {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .disabled(busy)
        .task(id: model.refreshID) { await resolve() }
        .confirmationDialog("Unlink this folder?", isPresented: $unlinking) {
            Button("Unlink", role: .destructive) {
                access.unlink()
                linked = false
                path = nil
                message = nil
            }
        } message: { Text("The folder and all of its files will stay on this Mac.") }
    }

    @ViewBuilder private var actions: some View {
        Button("Reveal in Finder", systemImage: "folder") {
            run { try await access.withFolder { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
        }
        Button("Open in VS Code", systemImage: "chevron.left.forwardslash.chevron.right") {
            run { try await access.openEditor() }
        }
    }

    private func pick() {
        run {
            try await access.choose()
            await resolve()
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task {
            busy = true
            message = nil
            defer { busy = false }
            do { try await action() }
            catch let problem as FolderAccess.Problem { message = problem.errorDescription }
            catch { message = "Couldn’t access the selected folder. Try relinking it." }
        }
    }

    private func resolve() async {
        linked = access.isLinked
        message = nil
        path = nil
        guard linked else { return }
        do { path = try await access.withFolder { $0.path } }
        catch let problem as FolderAccess.Problem { message = problem.errorDescription }
        catch { message = "Relink this folder to renew access." }
    }
}
