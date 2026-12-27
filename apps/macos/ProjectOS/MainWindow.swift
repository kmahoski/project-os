import SwiftUI

struct MainWindow: View {
    @Environment(Workspace.self) private var model
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            WorkspaceSidebar()
                .navigationSplitViewColumnWidth(min: 174, ideal: 204, max: 282)
        } detail: {
            VStack(spacing: 0) {
                if !model.online {
                    Banner(text: "Offline. Keep your draft and reconnect to save.", icon: "wifi.slash")
                }
                if let error = model.failure ?? model.refreshFailure ?? (
                    model.isLibrary ? model.listFailure : nil
                ),
                    model.editing == nil
                {
                    Banner(text: error, icon: "exclamationmark.triangle") {
                        Button("Retry") {
                            Task {
                                if let change = model.retry { await model.save(change) }
                                else { await model.refresh(manual: true) }
                            }
                        }
                        Button("Dismiss", systemImage: "xmark") {
                            model.failure = nil
                            model.retry = nil
                            model.refreshFailure = nil
                            model.listFailure = nil
                        }.labelStyle(.iconOnly)
                    }
                }
                GeometryReader { size in
                    if model.selected != nil && size.size.width >= 770 && !model.expandedProject {
                        HSplitView {
                            ProjectLibrary()
                                .frame(minWidth: 316, idealWidth: size.size.width * 0.49)
                            detail(canExpand: true).frame(minWidth: 426, idealWidth: size.size.width * 0.51)
                        }
                    } else if model.selected != nil {
                        detail(canExpand: size.size.width >= 770)
                    } else {
                        ProjectLibrary()
                    }
                }
            }
            .navigationTitle(model.savedView?.name ?? model.destination.rawValue)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    if model.selected != nil {
                        Button("Back to List", systemImage: "chevron.left") { model.select(nil) }
                            .help("Back to List").keyboardShortcut("[", modifiers: .command)
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.saving {
                        ProgressView().controlSize(.small).help("Saving…")
                    } else if let message = model.status {
                        Label(message, systemImage: "checkmark.circle").labelStyle(.titleAndIcon)
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Button(model.searchLabel, systemImage: "magnifyingglass") { model.search() }
                        .help(model.searchLabel + "  ⌘F")
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await model.refresh(manual: true) }
                    }
                    .help("Refresh  ⌘R")
                    Button("New Project", systemImage: "plus") { model.edit(Draft(.projects)) }
                        .help("New Project  ⌘N").accessibilityIdentifier("NewProject")
                }
            }
        }
        .sheet(isPresented: $model.showingJump, onDismiss: { model.jumpClosed() }) { QuickOpen() }
        .sheet(item: $model.editing) { draft in Editor(draft: draft).id(draft.id) }
        .sheet(item: $model.promptPreview) { preview in PromptSheet(prompt: preview.value) }
        .sheet(item: $model.handoff) { detail in HandoffSheet(detail: detail) }
        .confirmationDialog(
            (model.confirmation?.action ?? "Confirm") + "?",
            isPresented: Binding(get: { model.confirmation != nil }, set: { visible in
                if !visible {
                    model.confirmation = nil
                }
            }),
            titleVisibility: .visible,
            presenting: model.confirmation
        ) { pending in
            Button(pending.action, role: .destructive) {
                Task { await model.save(pending.change) }
            }
        } message: { pending in
            Text(verbatim: pending.message)
        }
    }

    @ViewBuilder private func detail(canExpand: Bool) -> some View {
        VStack(spacing: 0) {
            if let message = model.promptFailure, let request = model.failedPrompt {
                Banner(text: message, icon: "exclamationmark.triangle") {
                    Button("Retry") {
                        model.loadPrompt(request.info, copyOnly: request.copyOnly)
                    }
                    Button("Dismiss", systemImage: "xmark") {
                        model.clearPromptRequest()
                    }.labelStyle(.iconOnly)
                }
            }
            if let error = model.detailFailure {
                Banner(text: error, icon: "exclamationmark.triangle") {
                    Button("Retry") { model.select(model.selected, release: model.selectedRelease) }
                }
            }
            if let data = model.detail {
                ProjectDetail(detail: data, canExpand: canExpand).id(data.project.id)
            } else if model.opening {
                ProgressView("Opening Project…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Project Unavailable", systemImage: "folder.badge.questionmark",
                                       description: Text("Return to the list or try refreshing."))
            }
        }
    }
}

struct Banner<Actions: View>: View {
    var text: String
    var icon: String
    @ViewBuilder var actions: () -> Actions

    init(text: String, icon: String, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.text = text
        self.icon = icon
        self.actions = actions
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.orange)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            actions()
        }
        .controlSize(.small)
        .padding(.vertical, 9).padding(.horizontal, 16)
        .background(.orange.opacity(0.08))
    }
}

private struct WorkspaceSidebar: View {
    @Environment(Workspace.self) private var model

    private enum Selection: Hashable {
        case destination(Destination)
        case saved(UUID)
    }

    private var current: Binding<Selection?> {
        Binding(get: {
            if let view = model.savedView {
                return .saved(view.id)
            }
            return .destination(model.destination)
        }, set: { selection in
            switch selection {
            case let .destination(page):
                model.navigate(page)
            case let .saved(id):
                if let view = model.options.saved_filters.first(where: { $0.id == id }) {
                    model.openView(view)
                }
            case nil:
                break
            }
        })
    }

    var body: some View {
        List(selection: current) {
            Section("Workspace") {
                ForEach(Destination.allCases) { page in
                    Label(page.rawValue, systemImage: page.symbol)
                        .badge(count(page)).tag(Selection.destination(page))
                }
            }
            if !model.options.saved_filters.isEmpty {
                Section("Saved Views") {
                    ForEach(model.options.saved_filters) { view in
                        Label(
                            view.name,
                            systemImage: model.savedView?.id == view.id ? "bookmark.fill" : "bookmark"
                        )
                        .lineLimit(1).help(view.name)
                        .tag(Selection.saved(view.id))
                        .contextMenu {
                            Button("Open") { model.openView(view) }
                            Button("Rename…") { model.edit(Draft(view)) }
                            if model.canUpdateFilters(view) {
                                Button("Update Filters…") { model.updateFilters(view) }
                            }
                            Button("Remove…", role: .destructive) { model.confirmRemoval(view) }
                        }
                    }
                }
            }
            if !model.drafts.isEmpty {
                Section("Unsaved Drafts") {
                    ForEach(model.drafts) { draft in
                        Button {
                            if let id = draft.projectID, !draft.capture {
                                model.select(id)
                            }
                            model.edit(draft)
                        } label: {
                            Label(draft.sidebarTitle, systemImage: "pencil.line")
                                .lineLimit(1).help(draft.sidebarTitle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("WorkspaceSidebar")
        .accessibilityLabel("Workspace navigation")
        .safeAreaInset(edge: .top) {
            Button {
                model.clearPromptRequest()
                model.showingJump = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                    Text("Search or Jump").lineLimit(1)
                    Spacer(minLength: 3)
                    Text("⌘K").font(.caption).monospaced().accessibilityHidden(true)
                }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 30)
                    .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Search or Jump  ⌘K").padding(.horizontal, 12).padding(.vertical, 10)
        }
        .safeAreaInset(edge: .bottom) {
            SettingsLink {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Settings").font(.callout.weight(.medium)).lineLimit(1)
                        Text(model.account?.email ?? "").font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(14).help("Settings  ⌘,")
        }
    }

    private func count(_ page: Destination) -> Int {
        switch page {
        case .projects: model.options.active
        case .favorites: model.options.favorites
        case .archive: model.options.archived
        default: 0
        }
    }
}

struct ActivityTime: View {
    let date: Date
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(Day.activity(date, now: context.date))
                .lineLimit(1).help(date.formatted()).accessibilityLabel(date.formatted())
        }
    }
}

struct KindMark: View {
    let kind: String?
    var symbol: String {
        switch kind {
        case "Software": "chevron.left.forwardslash.chevron.right"
        case "Book": "book"
        case "Research": "text.book.closed"
        case "Knowledge Base": "books.vertical"
        case "Video": "video"
        case "Social Media": "antenna.radiowaves.left.and.right"
        case "Publishing System": "doc.on.doc"
        default: "folder"
        }
    }

    var color: Color {
        switch kind {
        case "Software": .indigo
        case "Research": .green
        case "Book": .orange
        case "Knowledge Base", "Publishing System": .teal
        case "Video", "Social Media": .purple
        default: .secondary
        }
    }

    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(color)
            .frame(width: 32, height: 32).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(kind ?? "Project")
    }
}

struct StatusLabel: View {
    let value: String
    private var presentation: (String, Color) {
        switch value {
        case "In Progress": ("circle.lefthalf.filled", .indigo)
        case "Ready": ("checkmark.circle", .indigo)
        case "Completed": ("checkmark.circle.fill", .green)
        case "Live": ("dot.radiowaves.left.and.right", .green)
        case "On Hold": ("pause.circle", .orange)
        case "Cancelled": ("slash.circle", .secondary)
        case "Planned": ("clock", .secondary)
        case "Retired", "Archived": ("archivebox", .secondary)
        default: ("circle.dashed", .secondary)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: presentation.0).foregroundStyle(presentation.1)
            Text(value)
        }.font(.callout.weight(.medium)).fixedSize().accessibilityElement(children: .combine)
    }
}
