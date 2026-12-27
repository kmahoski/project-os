import SwiftUI

extension ProjectAPI {
    func quickMatches(_ query: String) async throws -> [Summary] {
        var filters = FilterSet()
        filters.query = query
        var archived = filters
        archived[flag: "archived"] = true
        async let activePage = projects(filters, sort: "activity", descending: true, offset: 0, limit: 6)
        async let archivePage = projects(archived, sort: "activity", descending: true, offset: 0, limit: 3)
        return try await activePage.items + archivePage.items
    }
}

private enum JumpScope: String, CaseIterable {
    case all = "All"
    case releases = "Releases"
    case views = "Views"
    case drafts = "Drafts"
}

struct QuickOpen: View {
    @Environment(Workspace.self) private var model
    @State private var query = ""
    @State private var scope: JumpScope = .all
    @State private var fetched = ""
    @State private var matches: [Summary] = []
    @State private var retry = 0
    @State private var failed = false
    @State private var selected = 0
    @State private var pendingOpen: String?

    private enum Result: Identifiable {
        case project(Summary)
        case release(QueueItem)
        case draft(Draft)
        case saved(SavedFilter)
        case destination(Destination)

        var id: String {
            switch self {
            case let .project(item): "project-" + item.id.uuidString
            case let .release(item): "release-" + item.id.uuidString
            case let .draft(item): "draft-" + item.id.uuidString
            case let .saved(view): "saved-" + view.id.uuidString
            case let .destination(target): target.rawValue
            }
        }
    }

    private var term: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searching: Bool {
        scope == .all && !term.isEmpty && term != fetched
    }

    private var results: [Result] {
        var items: [Result] = []
        if scope == .all {
            items = (term.isEmpty ? model.recent : searching ? [] : matches).map(Result.project)
        }
        if scope == .all || scope == .views {
            items += model.options.saved_filters.filter {
                term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
            }.map(Result.saved)
        }
        if scope == .all || scope == .drafts {
            items += model.drafts.filter {
                term.isEmpty || $0.sidebarTitle.localizedCaseInsensitiveContains(term)
            }.map(Result.draft)
        }
        if scope == .all {
            items += Destination.allCases.filter {
                term.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(term)
            }.map(Result.destination)
        }
        if scope == .releases || (scope == .all && !term.isEmpty && !searching) {
            let terms = term.lowercased().split(whereSeparator: \.isWhitespace)
            let releases = model.queue.filter { $0.matches(terms, includeProject: scope == .releases) }
            items += releases.prefix(scope == .all ? 6 : releases.count).map(Result.release)
        }
        return items
    }

    var body: some View {
        let results = self.results
        VStack(alignment: .leading, spacing: 0) {
            JumpSearchField(text: $query, scope: scope, move: move, open: {
                if searching {
                    pendingOpen = term
                    return
                }
                guard results.indices.contains(selected) else { return }
                if case let .saved(view) = results[selected],
                   NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                {
                    model.jump(to: Draft(view))
                } else {
                    choose(results[selected])
                }
            }, close: { model.showingJump = false })
                .frame(height: 30).padding(.horizontal, 16).padding(.top, 14)
            Picker("Search in", selection: $scope) {
                ForEach(JumpScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.vertical, 9)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if searching {
                            ProgressView("Finding Projects…").controlSize(.small).padding(10)
                        } else if scope == .all && failed && !term.isEmpty {
                            Banner(text: "Couldn’t search projects.", icon: "wifi.exclamationmark") {
                                Button("Retry") { retry += 1 }
                            }
                        } else if results.isEmpty {
                            Text(scope == .drafts && term
                                .isEmpty ? "No kept drafts in this session." : "No matching results.")
                                .foregroundStyle(.secondary).padding(12)
                        }
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                            row(item, index: index).id(item.id)
                        }
                    }.padding(9)
                }
                .onChange(of: selected) { _, index in
                    if results.indices.contains(index) {
                        reader.scrollTo(results[index].id)
                    }
                }
                .onChange(of: results.map(\.id)) { _, ids in
                    selected = 0
                    if let id = ids.first {
                        reader.scrollTo(id, anchor: .top)
                    }
                }
            }
            Divider()
            HStack(spacing: 14) {
                Text("↑↓  Navigate")
                Text("↩  Open")
                if results.indices.contains(selected), case let .saved(view) = results[selected] {
                    Button("Rename…") { model.jump(to: Draft(view)) }.keyboardShortcut(.return, modifiers: .shift)
                }
                Spacer()
                Button("Cancel") { model.showingJump = false }.keyboardShortcut(.cancelAction)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 10)
        }.frame(width: 508, height: 416)
            .onChange(of: term) { _, value in
                if pendingOpen != value {
                    pendingOpen = nil
                }
            }
            .onChange(of: scope) { _, _ in
                pendingOpen = nil
                selected = 0
            }
            .task(id: [term, scope.rawValue, String(retry)]) { await update(term) }
    }

    private func row(_ item: Result, index: Int) -> some View {
        Button { choose(item) } label: {
            HStack(spacing: 10) {
                switch item {
                case let .project(match):
                    let p = match.project
                    KindMark(kind: p.kind)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: p.name).fontWeight(.medium).lineLimit(1)
                        Text([p.archived_at == nil ? p.status.rawValue : "Archived", p.kind, p.next_action]
                            .compactMap { $0 }.joined(separator: " · ")).font(.callout)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                case let .release(item):
                    let r = item.release
                    Image(systemName: "paperplane").frame(width: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text([r.label, r.format, r.version].compactMap { $0 }.joined(separator: " · "))
                            .fontWeight(.medium).lineLimit(1)
                        Text([item.projectName, r.channel, r.state.rawValue].joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                case let .draft(draft):
                    Image(systemName: "pencil.line").frame(width: 32)
                    Text(verbatim: draft.sidebarTitle).lineLimit(1)
                    Text("Kept draft").font(.callout).foregroundStyle(.secondary)
                case let .saved(view):
                    Image(systemName: "bookmark").frame(width: 32)
                    Text(view.name).lineLimit(1)
                case let .destination(page):
                    Image(systemName: page.symbol).frame(width: 32)
                    Text(page.rawValue)
                }
                Spacer()
                if selected == index {
                    Image(systemName: "return").foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 9).padding(.vertical, 8)
                .background(selected == index ? Color.accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == index ? .isSelected : [])
    }

    private func update(_ value: String) async {
        guard scope == .all, !value.isEmpty, let service = model.api else {
            fetched = ""
            matches = []
            failed = false
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(160))
            let list = try await service.quickMatches(value)
            guard !Task.isCancelled else { return }
            matches = list
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            matches = []
            failed = true
        }
        fetched = value
        if pendingOpen == value, !failed, model.showingJump, let first = results.first {
            pendingOpen = nil
            choose(first)
        }
    }

    private func move(_ delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        selected = (selected + delta + count) % count
    }

    private func choose(_ item: Result) {
        pendingOpen = nil
        model.showingJump = false
        switch item {
        case let .project(project): model.jump(to: project)
        case let .release(item): model.jump(to: item)
        case let .draft(draft): model.jump(to: draft)
        case let .destination(destination): model.navigate(destination)
        case let .saved(view): model.openView(view)
        }
    }
}

/// Keep insertion point and composition in the AppKit field while the arrows
/// move through the results. The default field editor otherwise consumes them.
private struct JumpSearchField: NSViewRepresentable {
    @Binding var text: String
    let scope: JumpScope
    let move: (Int) -> Void
    let open: () -> Void
    let close: () -> Void

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: JumpSearchField
        init(_ parent: JumpSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.open()
            case #selector(NSResponder.cancelOperation(_:)): parent.close()
            default: return false
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let search = NSSearchField()
        search.controlSize = .large
        search.font = .systemFont(ofSize: 14)
        search.placeholderString = "Find a project, release or saved view"
        search.setAccessibilityLabel("Search or Jump")
        search.setAccessibilityHelp("Use Up and Down to select a result, Return to open it, or Escape to close.")
        search.delegate = context.coordinator
        search.maximumRecents = 0
        search.recentsAutosaveName = nil
        DispatchQueue.main.async { search.window?.makeFirstResponder(search) }
        return search
    }

    func updateNSView(_ search: NSSearchField, context: Context) {
        if context.coordinator.parent.scope != scope {
            search.placeholderString = scope == .all ? "Find a project, release or saved view" : "Search " + scope
                .rawValue.lowercased()
            DispatchQueue.main.async { search.window?.makeFirstResponder(search) }
        }
        context.coordinator.parent = self
        if search.stringValue != text {
            search.stringValue = text
        }
    }
}
