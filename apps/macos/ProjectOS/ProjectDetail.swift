import SwiftUI

private struct ProjectName: View {
    let name: String
    @State private var expanded = false
    @State private var collapsedHeight = CGFloat.zero
    @State private var naturalHeight = CGFloat.zero

    private var title: some View {
        Text(verbatim: name)
            .font(.title.weight(.semibold))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            title.lineLimit(expanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if !expanded {
                        collapsedHeight = height
                    }
                }
                .background(alignment: .topLeading) {
                    title.lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { naturalHeight = $0 }
                        .hidden().accessibilityHidden(true)
                }
            if expanded || (collapsedHeight > 0 && naturalHeight > collapsedHeight + 1) {
                Button(expanded ? "Show Less" : "Show Full Name") { expanded.toggle() }
                    .buttonStyle(.link)
            }
        }
    }
}

struct ProjectDetail: View {
    @Environment(Workspace.self) private var model
    let detail: Detail
    var canExpand = false
    private var p: Project {
        detail.project
    }

    var body: some View {
        VStack(spacing: 0) {
            sectionControls
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 21) {
                        heading
                        switch model.tab {
                        case .resume: resume
                        case .overview: overview
                        case .tools: tools
                        case .prompts: prompts
                        case .notes: notes
                        case .links: links
                        case .releases: releases
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(22)
                    .frame(maxWidth: .infinity)
                }.task(id: model.selectedRelease) {
                    guard model.tab == .releases, let id = model.selectedRelease else { return }
                    await Task.yield()
                    if !Task.isCancelled {
                        reader.scrollTo(id, anchor: .center)
                    }
                }
            }.id(model.tab)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var sectionControls: some View {
        @Bindable var model = model
        return HStack {
            ViewThatFits(in: .horizontal) {
                Picker("Section", selection: $model.tab) {
                    ForEach(DetailTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Picker("Section", selection: $model.tab) {
                    ForEach(DetailTab.allCases) { tab in
                        Label(tab == .resume ? "Resume Project" : tab.rawValue, systemImage: tab.symbol).tag(tab)
                    }
                }
                .labelsHidden().fixedSize().help("Project Sections")
            }
            Spacer()
            if canExpand {
                Button(model.expandedProject ? "Show Project List" : "Expand Project",
                       systemImage: model
                           .expandedProject ? "arrow.down.right.and.arrow.up.left" :
                           "arrow.up.left.and.arrow.down.right")
                {
                    model.expandedProject.toggle()
                }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(model.expandedProject ? "Show Project List" : "Expand Project")
            }
            Button(
                p.favorite ? "Remove from Favorites" : "Add to Favorites",
                systemImage: p.favorite ? "star.fill" : "star"
            ) {
                model.updateProject(p, ["favorite": .bool(!p.favorite)])
            }.foregroundStyle(p.favorite ? Color.orange : Color.secondary)
                .help(p.favorite ? "Remove from Favorites" : "Add to Favorites")
                .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(model.saving)
            Button("Edit Project", systemImage: "pencil") {
                model.edit(Draft(p, tab: model.tab == .tools ? .tools : .overview))
            }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Edit Project")
            Menu {
                ProjectMenu(p: p)
                Divider()
                ForEach(DetailTab.allCases) { tab in
                    Button(tab.rawValue, systemImage: tab.symbol) { model.tab = tab }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Project Actions")
            Button("Close Project", systemImage: "xmark") { model.select(nil) }
                .buttonStyle(.borderless).labelStyle(.iconOnly).help("Close Project")
        }
        .padding(.horizontal, 18).frame(height: 48)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                KindMark(kind: p.kind)
                ProjectName(name: p.name).id(p.name)
            }
            HStack(spacing: 10) {
                StatusLabel(value: p.status.rawValue)
                if p.archived_at != nil {
                    StatusLabel(value: "Archived")
                }
                Text([p.kind, p.client].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if model.tab == .resume {
                ViewThatFits(in: .horizontal) {
                    HStack { copyActions }
                    VStack(alignment: .leading) { copyActions }
                }
            }
        }
    }

    @ViewBuilder private var copyActions: some View {
        Button("Copy Handoff…", systemImage: "doc.on.clipboard") {
            model.clearPromptRequest()
            model.handoff = detail
        }
        .buttonStyle(.borderedProminent).accessibilityIdentifier("CopyHandoff")
        if let latest = detail.prompts.first {
            Button("Copy Prompt", systemImage: "doc.on.doc") {
                model.loadPrompt(latest, copyOnly: true)
            }.disabled(model.pendingPrompt?.info.id == latest.id)
        } else {
            Button("Add Prompt…", systemImage: "plus") { model.edit(Draft(.prompts, in: detail)) }
        }
    }

    private var nextAction: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Next Action", systemImage: "arrow.right.circle").font(.headline).foregroundStyle(.indigo)
                Spacer()
                Button("Edit") { model.edit(Draft(p)) }.buttonStyle(.link)
            }
            Text(p.next_action ?? "Add the next step so it’s here when you return.")
                .font(.system(size: 14, weight: .medium)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if p.target_date != nil {
                ProjectTarget(project: p, format: .detail).font(.callout)
            }
        }
        .padding(14).background(.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var resume: some View {
        nextAction
        VStack(alignment: .leading, spacing: 11) {
            sectionHeader("Workspace", action: "Manage") { model.tab = .links }
            LabeledContent {
                if let chat = detail.links.first(where: \.original) {
                    WebLink(title: chat.label, url: webURL(chat.url))
                } else {
                    Button("Add Chat…") {
                        model.edit(Draft(.links, in: detail, initial: ["original": .bool(true)]))
                    }
                    .buttonStyle(.link)
                }
            } label: { Label("Original Chat", systemImage: "message") }
            LabeledContent {
                if let repo = detail.repositories.first(where: \.is_primary) {
                    WebLink(title: repo.label, url: webURL(repo.url))
                } else {
                    Button("Add Repository…") {
                        model.edit(Draft(.repositories, in: detail, initial: ["is_primary": .bool(true)]))
                    }.buttonStyle(.link)
                }
            } label: { Label("Primary Repository", systemImage: "point.3.connected.trianglepath.dotted") }
        }
        if let api = model.api, let owner = model.account?.id {
            Divider()
            LocalFolder(access: FolderAccess(scope: FolderScope(
                endpoint: api.endpoint,
                owner: owner,
                project: p.id
            )))
            .id(p.id)
        }
        Divider()
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader("Master Prompt", action: "History") { model.tab = .prompts }
            if let info = detail.prompts.first {
                promptRow(info)
            } else {
                Text("No prompt saved yet.").foregroundStyle(.secondary)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Latest Note").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Add Note…", systemImage: "square.and.pencil") { model.edit(Draft(.notes, in: detail)) }
                    .buttonStyle(.link).help("Add Note  ⇧⌘N")
                if !detail.notes.isEmpty {
                    Button("View All") { model.tab = .notes }.buttonStyle(.link)
                }
            }
            if let note = detail.notes.first {
                noteRow(note, actions: false)
            } else {
                Text("Capture decisions or leave yourself a reminder.").foregroundStyle(.secondary)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader("Upcoming Release", action: detail.upcoming == nil ? "Add Release…" : "View All") {
                if detail.upcoming == nil {
                    model.edit(Draft(.releases, in: detail))
                } else {
                    model.tab = .releases
                }
            }
            if let release = detail.upcoming {
                releaseRow(release, actions: false)
            } else {
                Text("No upcoming release.").foregroundStyle(.secondary)
            }
        }
        if !p.stack.isEmpty {
            fact("Stack", p.stack.joined(separator: ", "))
        }
        if let date = Day.event(p.last_activity_at) {
            Text("Last activity · " + date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var overview: some View {
        nextAction
        if let description = p.description {
            Text(description).textSelection(.enabled)
        }
        sectionHeader("Overview", action: "Edit…") { model.edit(Draft(p)) }
        VStack(alignment: .leading, spacing: 10) {
            fact("Project Date", Day.label(p.project_date))
            fact("Priority", p.priority.rawValue)
            if let target = p.target_date {
                fact("Target Date", Day.label(target))
            }
            fact("Created", Day.event(p.created_at)?.formatted())
            fact("Last Edited", Day.event(p.updated_at)?.formatted())
            fact("Last Activity", Day.event(p.last_activity_at)?.formatted())
            if let archived = p.archived_at {
                fact("Archived", Day.event(archived)?.formatted())
            }
        }
        Divider()
        sectionHeader("Organization", action: "Edit…") { model.edit(Draft(p, tab: .organization)) }
        VStack(alignment: .leading, spacing: 10) {
            fact("Kind", p.kind ?? "Unspecified")
            fact("Client or Collection", p.client)
            fact("Categories", p.categories.joined(separator: ", "))
            fact("Tags", p.tags.joined(separator: ", "))
        }
    }

    @ViewBuilder private var tools: some View {
        sectionHeader("Tools & Stack", action: "Edit…") { model.edit(Draft(p, tab: .tools)) }
        VStack(alignment: .leading, spacing: 14) {
            fact("AI Tools", p.ai_tools.joined(separator: ", "))
            fact("Models", p.models.joined(separator: ", "))
            fact("IDEs or Editors", p.ides.joined(separator: ", "))
            fact("Technology Stack", p.stack.joined(separator: ", "))
            fact("Target Platforms", p.platforms.joined(separator: ", "))
            if p.structure != .none {
                fact("Repository Structure", p.structure.rawValue)
            }
            if p.structure == .none && [p.stack, p.ai_tools, p.ides, p.models, p.platforms].allSatisfy(\.isEmpty) {
                Text("Add tools and technologies when they’re useful.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var notes: some View {
        sectionHeader("Note History", action: "Add Note…") { model.edit(Draft(.notes, in: detail)) }
        if detail.notes.isEmpty {
            Text("No notes yet.").foregroundStyle(.secondary)
        } else {
            let search = HistorySearch(model.historyQuery)
            let matches = detail.notes.filter(search.matches)
            HistoryField(prompts: false, count: matches.count, total: detail.notes.count)
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(matches) { note in
                    noteRow(note)
                    Divider()
                }
            }
        }
    }

    private func noteRow(_ note: Note, actions: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    if let title = note.title {
                        Text(title).fontWeight(.semibold)
                    }
                    Text(Day.label(note.note_date) + (note.revision > 1 ? " · Edited" : "")).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if actions {
                    itemActions(note)
                }
            }
            MarkdownNote(bodyText: note.body).textSelection(.enabled)
        }
    }

    @ViewBuilder private var prompts: some View {
        sectionHeader("Prompt History", action: "New Version…") { model.edit(Draft(.prompts, in: detail)) }
        if detail.prompts.isEmpty {
            Text("Save your first prompt to begin a version history.").foregroundStyle(.secondary)
        } else {
            let search = HistorySearch(model.historyQuery, prompts: true)
            let matches = detail.prompts.filter { search.matches($0, current: $0.id == detail.prompts.first?.id) }
            HistoryField(prompts: true, count: matches.count, total: detail.prompts.count)
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(matches) { info in
                    promptRow(info)
                    Divider()
                }
            }
        }
    }

    private func promptRow(_ info: PromptInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Version \(info.version)").fontWeight(.semibold)
                if info.id == detail.prompts.first?.id {
                    Text("Current").font(.caption).foregroundStyle(.green)
                }
                Spacer()
                if model.pendingPrompt?.info.id == info.id {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading Prompt")
                }
                Button("View Text") { model.loadPrompt(info, copyOnly: false) }
                    .disabled(model.pendingPrompt?.info.id == info.id)
                    .accessibilityLabel("View Prompt Version \(info.version)")
                Button("Copy Prompt", systemImage: "doc.on.doc") {
                    model.loadPrompt(info, copyOnly: true)
                }
                .disabled(model.pendingPrompt?.info.id == info.id)
                .labelStyle(.iconOnly).help("Copy Prompt Version \(info.version)")
                .accessibilityLabel("Copy Prompt Version \(info.version)")
            }
            Text([Day.event(info.created_at)?.formatted(), info.tool].compactMap { $0 }.joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
            if let summary = info.summary {
                Text(summary).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var links: some View {
        sectionHeader("Conversations & Links", action: "Add Link…") {
            model.edit(Draft(
                .links,
                in: detail,
                initial: ["original": .bool(!detail.links.contains(where: \.original))]
            ))
        }
        if detail.links.isEmpty {
            Text("Add an original discussion or reference.").foregroundStyle(.secondary)
        }
        ForEach(detail.links) { link in
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    WebLink(title: link.label, url: webURL(link.url))
                    Text(link.original ? "Original Ideation Thread" : link.kind.rawValue)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                itemActions(link)
            }
        }
        Divider()
        sectionHeader("Repositories", action: "Add Repository…") {
            model.edit(Draft(
                .repositories,
                in: detail,
                initial: ["is_primary": .bool(!detail.repositories.contains(where: \.is_primary))]
            ))
        }
        if detail.repositories.isEmpty {
            Text("No repositories linked.").foregroundStyle(.secondary)
        }
        ForEach(detail.repositories) { repo in
            let linked = detail.releases.filter { $0.repository_id == repo.id }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    WebLink(title: repo.label, url: webURL(repo.url))
                    Text([repo.is_primary ? "Primary" : nil, repo.visibility.rawValue, repo.default_branch]
                        .compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                    if !linked.isEmpty {
                        Text("Unlink these releases before removing this repository.")
                            .font(.callout).foregroundStyle(.secondary)
                        ForEach(linked) { release in
                            Button("Edit " + ChangeConfirmation.label(for: release), systemImage: "pencil") {
                                model.edit(Draft(release))
                            }.buttonStyle(.link)
                        }
                    }
                }
                Spacer()
                itemActions(repo, canRemove: linked.isEmpty)
            }
        }
    }

    @ViewBuilder private var releases: some View {
        sectionHeader("Releases", action: "Add Release…") { model.edit(Draft(.releases, in: detail)) }
        if detail.releases.isEmpty {
            Text("No releases recorded.").foregroundStyle(.secondary)
        }
        if let selected = model.selectedRelease, !detail.releases.contains(where: { $0.id == selected }) {
            Text("The selected release is no longer available.").foregroundStyle(.secondary)
        }
        ForEach(detail.releases) { release in
            let highlighted = model.selectedRelease == release.id
            releaseRow(release)
                .padding(highlighted ? 13 : 0)
                .background(
                    highlighted ? Color.indigo.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .overlay(alignment: .leading) {
                    if highlighted {
                        Capsule().fill(.indigo).frame(width: 3).padding(.vertical, 5)
                    }
                }
                .id(release.id)
                .accessibilityAddTraits(highlighted ? .isSelected : [])
            if release.id != detail.releases.last?.id {
                Divider()
            }
        }
    }

    private func releaseRow(_ release: Release, actions: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                WebLink(title: release.label, url: detail.url(for: release))
                Spacer()
                StatusLabel(value: release.state.rawValue)
                if actions {
                    itemActions(release)
                }
            }
            Text([release.channel, release.format, release.version, release.visibility.rawValue].compactMap { $0 }
                .joined(separator: " · "))
                .foregroundStyle(.secondary).font(.callout)
            if let repo = detail.repositories.first(where: { $0.id == release.repository_id }) {
                Text((release.url == nil ? "Uses link to " : "Linked to ") + repo.label + " · " + repo.visibility
                    .rawValue)
                    .foregroundStyle(.secondary).font(.callout)
            }
            if let date = release.planned_date {
                fact("Planned Date", Day.label(date))
            }
            if let date = release.actual_date {
                fact("Released", Day.label(date))
            }
        }
    }

    private func itemActions<T: Editable>(_ item: T, canRemove: Bool = true) -> some View {
        Menu {
            Button("Edit…", systemImage: "pencil") { model.edit(Draft(item)) }
            Button("Remove…", systemImage: "trash", role: .destructive) { model.confirmRemoval(item) }
                .disabled(!canRemove)
        } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(T.kindOfRecord.label + " Actions · " + ChangeConfirmation.label(for: item))
    }

    private func sectionHeader(_ label: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            Text(label).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action, action: perform).buttonStyle(.link)
        }
    }

    @ViewBuilder private func fact(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title).foregroundStyle(.secondary).frame(width: 117, alignment: .leading)
                Text(verbatim: value).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }
}

private struct HistoryField: View {
    @Environment(Workspace.self) private var model
    @FocusState private var focused: Bool
    let prompts: Bool
    let count: Int
    let total: Int

    private var title: String {
        prompts ? "Search Prompt History" : "Search Notes"
    }

    private var countLabel: String {
        let unit = prompts ? (total == 1 ? "version" : "versions") : (total == 1 ? "note" : "notes")
        return "\(count) of \(total) \(unit)"
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(prompts ? "Find a version" : "Find a note", text: $model.historyQuery)
                    .textFieldStyle(.roundedBorder).focused($focused).accessibilityLabel(title)
                    .autocorrectionDisabled()
                    .onChange(of: model.focusHistory) { focused = true }
                    .onExitCommand {
                        if model.historyQuery.isEmpty {
                            focused = false
                        } else {
                            model.historyQuery = ""
                        }
                    }
                if !model.historyQuery.isEmpty {
                    Button("Clear History Search", systemImage: "xmark.circle.fill") {
                        model.historyQuery = ""
                        focused = true
                    }.buttonStyle(.plain).labelStyle(.iconOnly).help("Clear History Search")
                }
            }
            HStack(alignment: .top) {
                Text(prompts ? "Version, tool, date or summary" : "Title, text or date")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(countLabel).monospacedDigit().fixedSize()
            }.font(.callout).foregroundStyle(.secondary)
            if count == 0 {
                Text(prompts ? "No matching versions. Prompt text isn’t searched." : "No matching notes.")
                    .foregroundStyle(.secondary).padding(.top, 10)
            }
        }
    }
}

private struct WebLink: View {
    let title: String
    let url: URL?
    var body: some View {
        if let url {
            Link(destination: url) {
                HStack(spacing: 4) {
                    Text(title).lineLimit(2)
                    Image(systemName: "arrow.up.right").font(.caption)
                }
            }
        } else { Text(title).fontWeight(.medium) }
    }
}
