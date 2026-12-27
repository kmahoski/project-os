import SwiftUI

struct ProjectLibrary: View {
    @Environment(Workspace.self) private var model

    var body: some View {
        switch model.destination {
        case .home: HomeView()
        case .queue: PublishingQueue()
        default: ProjectList()
        }
    }
}

struct ProjectTarget: View {
    enum Format { case row, home, detail }
    let project: Project
    var format = Format.row
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.backgroundProminence) private var prominence

    // AppKit draws a selected list row over the user's accent color.
    // Let it use its contrasting foreground instead of tinting the label.
    private func foreground(_ timing: String?) -> Color {
        if prominence == .increased {
            return .primary
        }
        if timing == "Overdue" {
            return colorScheme == .dark ? Color(red: 0.95, green: 0.74, blue: 0.45) :
                Color(red: 0.54, green: 0.32, blue: 0.05)
        }
        if timing == "Today" {
            return colorScheme == .dark ? Color(red: 0.59, green: 0.79, blue: 1) :
                Color(red: 0.12, green: 0.34, blue: 0.62)
        }
        return .secondary
    }

    var body: some View {
        if let value = project.target_date, let date = Day.date(value) {
            TimelineView(.everyMinute) { context in
                let day = Day.string(context.date)
                let timing = project.targetTiming(on: day)
                let absolute = Day.label(value)
                let short = value.prefix(4) == day.prefix(4) ? date
                    .formatted(.dateTime.month(.abbreviated).day()) : absolute
                let title = timing ?? (format == .home ? "" : "Target")
                let label = format == .detail ? title + " · " + absolute : timing == "Today" ? "Today" :
                    title.isEmpty ? short : title + " · " + short
                Text(label).lineLimit(1).fontWeight(timing == nil ? .regular : .semibold)
                    .foregroundStyle(foreground(timing))
                    .help("Target · " + absolute)
                    .accessibilityLabel((timing ?? "Target") + " · " + absolute)
            }
        }
    }
}

private struct ProjectSubtitle: View {
    let project: Project
    var compact = false

    var body: some View {
        HStack(spacing: 5) {
            if project.target_date != nil {
                ProjectTarget(project: project).layoutPriority(1)
            }
            if let action = project.next_action ?? project.description {
                if project.target_date != nil {
                    Text("·")
                }
                Text(action).lineLimit(compact ? 2 : 1)
            } else if project.target_date == nil {
                Text("No next action")
            }
        }.font(.callout).foregroundStyle(.secondary)
    }
}

struct ProjectRow: View {
    @Environment(Workspace.self) private var model
    let item: Summary
    var compact = false
    @State private var hovering = false
    private var p: Project {
        item.project
    }

    var body: some View {
        Group {
            if model.isLibrary {
                // The enclosing List owns mouse and keyboard selection.
                content
            } else {
                Button {
                    model.select(item.id)
                    model.tab = .resume
                } label: {
                    content.background(
                        model.selected == item.id && model.selectedRelease == nil ? Color.accentColor
                            .opacity(0.13) :
                            hovering ? Color.secondary.opacity(0.07) : .clear,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
            }
        }
        .contextMenu { ProjectMenu(p: p) }
        .accessibilityIdentifier("ProjectRow-" + item.id.uuidString)
    }

    @ViewBuilder private var metadata: some View {
        StatusLabel(value: p.status.rawValue)
        if let date = Day.event(p.last_activity_at) {
            ActivityTime(date: date).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var content: some View {
        HStack(spacing: 11) {
            KindMark(kind: p.kind)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(p.name).font(.body.weight(.semibold)).lineLimit(compact ? 2 : 1).help(p.name)
                    if model.isLibrary {
                        ProjectFlags(project: p)
                    }
                }
                ProjectSubtitle(project: p, compact: compact)
                if model.isLibrary {
                    Text([p.kind, p.stack.isEmpty ? nil : p.stack.joined(separator: ", "), item.publication]
                        .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if compact {
                    HStack { metadata }
                }
            }
            Spacer(minLength: 0)
            if !compact {
                VStack(alignment: .trailing, spacing: 5) { metadata }
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 8)
        .contentShape(Rectangle())
    }
}

private struct ProjectFlags: View {
    let project: Project
    var body: some View {
        if project.favorite {
            Image(systemName: "star.fill").foregroundStyle(.orange).font(.caption)
                .accessibilityLabel("Favorite")
        }
        if project.priority == .urgent || project.priority == .high {
            Image(systemName: "flag.fill")
                .foregroundStyle(project.priority == .urgent ? Color.red : Color.orange)
                .font(.caption).accessibilityLabel(project.priority.rawValue + " priority")
        }
    }
}

struct ProjectMenu: View {
    @Environment(Workspace.self) private var model
    let p: Project
    var body: some View {
        Button("Resume Project", systemImage: "arrow.right.circle") {
            model.select(p.id)
            model.tab = .resume
        }
        Button("Edit Project…", systemImage: "pencil") { model.edit(Draft(p)) }
        Button(
            p.favorite ? "Remove from Favorites" : "Add to Favorites",
            systemImage: p.favorite ? "star.slash" : "star"
        ) {
            model.updateProject(p, ["favorite": .bool(!p.favorite)])
        }
        Divider()
        Button(p.archived_at == nil ? "Archive…" : "Restore", systemImage: "archivebox") {
            model.updateProject(p, ["archived": .bool(p.archived_at == nil)], confirm: p.archived_at == nil)
        }
    }
}

private struct ProjectList: View {
    @Environment(Workspace.self) private var model
    @FocusState private var searching: Bool
    @FocusState private var rowsFocused: Bool
    @State private var showFilters = false
    private var query: Binding<String> {
        Binding(get: { model.filters.query }, set: {
            model.filters.query = $0
            model.loadList(reset: true, debounce: true)
        })
    }

    private var narrowed: Bool {
        model.filters.fields.keys.contains { !["favorite", "archived"].contains($0) } ||
            (model.destination == .archive && model.filters[flag: "favorite"])
    }

    private var hasChips: Bool {
        (model.destination == .archive && model.filters[flag: "favorite"]) ||
            WorkspaceOptions.dimensions.contains { !model.filters[$0.0].isEmpty }
    }

    private var resultsLabel: String {
        let name = model.savedView?.name ?? model.destination.rawValue
        return name + " results"
    }

    private var selected: Binding<UUID?> {
        Binding(get: { model.selected }, set: {
            if let id = $0, id != model.selected {
                model.select(id)
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            if model.page.items.isEmpty && model.loading {
                ProgressView("Finding Projects…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.page.items.isEmpty && model.listFailure != nil {
                ContentUnavailableView("Projects Unavailable", systemImage: "wifi.exclamationmark",
                                       description: Text("Refresh to retry this search."))
            } else if model.page.items.isEmpty {
                ContentUnavailableView {
                    Label(
                        narrowed ? "No Matches" : "No Projects Here",
                        systemImage: narrowed ? "magnifyingglass" : "folder"
                    )
                } description: {
                    Text(narrowed ? "Try fewer filters or include notes and prompts." :
                        "This view has no projects yet.")
                } actions: {
                    if narrowed || model.offset > 0 {
                        Button("Clear Filters") { model.navigate(model.destination) }
                    } else if model.destination == .projects {
                        Button("New Project…") { model.edit(Draft(.projects)) }
                    }
                }
            } else {
                GeometryReader { size in
                    if size.size.width >= 785 {
                        @Bindable var model = model
                        Table(model.page.items, selection: selected, sortOrder: $model.tableSort) {
                            TableColumn("Name", value: \.project.name) { item in
                                nameColumn(item)
                            }.width(min: 168, ideal: 290)
                            TableColumn("Status", value: \.project.status.rawValue) { item in
                                StatusLabel(value: item.project.status.rawValue)
                            }.width(100)
                            TableColumn("Kind", value: \.kindLabel) { item in
                                Text(item.kindLabel).lineLimit(1).help(item.kindLabel)
                            }.width(min: 70, ideal: 104)
                            TableColumn("Stack", value: \.stackLabel) { item in
                                Text(item.stackLabel.isEmpty ? "—" : item.stackLabel).lineLimit(1)
                                    .help(item.stackLabel)
                            }.width(min: 88, ideal: 132)
                            TableColumn("Publication", value: \.live) { item in
                                Text(item.publication).lineLimit(1).help(item.publication)
                                    .foregroundStyle(item.live > 0 ? Color.green : Color.secondary)
                            }.width(min: 105, ideal: 123)
                            TableColumn("Activity", value: \.project.last_activity_at) { item in
                                if let date = Day.event(item.project.last_activity_at) {
                                    ActivityTime(date: date)
                                }
                            }.width(85)
                        }
                        .accessibilityLabel(resultsLabel)
                        .alternatingRowBackgrounds(.disabled)
                        .contextMenu(forSelectionType: UUID.self) { selection in
                            if let item = model.page.items.first(where: { selection.contains($0.id) }) {
                                ProjectMenu(p: item.project)
                            }
                        }
                    } else {
                        ScrollViewReader { reader in
                            List(model.page.items, selection: selected) { item in
                                ProjectRow(item: item, compact: size.size.width < 405)
                                    .tag(item.id).listRowSeparator(.hidden)
                            }
                            .listStyle(.inset)
                            .accessibilityLabel(resultsLabel)
                            .focused($rowsFocused)
                            .task {
                                // Selecting a table row can replace the table with this list.
                                // Restore its keyboard focus and keep the chosen row in view.
                                await Task.yield()
                                guard !Task.isCancelled, let id = model.selected, !searching,
                                      model.page.items.contains(where: { $0.id == id }) else { return }
                                reader.scrollTo(id)
                                rowsFocused = true
                            }
                        }
                    }
                }.disabled(model.replacingRows)
                Divider()
                HStack {
                    Text(
                        "\(model.loadedOffset + 1)–\(model.loadedOffset + model.page.items.count) of \(model.page.total)"
                    )
                    .monospacedDigit()
                    Spacer()
                    Button("Previous Page", systemImage: "chevron.left") {
                        model.offset = max(0, model.loadedOffset - 40)
                        model.loadList()
                    }.disabled(model.loadedOffset == 0 || model.loading)
                    Button("Next Page", systemImage: "chevron.right") {
                        model.offset = model.loadedOffset + 40
                        model.loadList()
                    }.disabled(model.loadedOffset + 40 >= model.page.total || model.loading)
                }
                .labelStyle(.iconOnly).font(.callout).foregroundStyle(.secondary).padding(10)
            }
        }
        .onChange(of: model.focusSearch, initial: true) { _, value in
            if value > 0 {
                searching = true
                model.focusSearch = 0
            }
        }
    }

    private func nameColumn(_ item: Summary) -> some View {
        let p = item.project
        return HStack(spacing: 10) {
            KindMark(kind: p.kind)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(p.name).fontWeight(.semibold).lineLimit(1)
                    ProjectFlags(project: p)
                }
                ProjectSubtitle(project: p)
            }
        }.padding(.vertical, 9)
            .help([p.name, p.next_action].compactMap { $0 }.joined(separator: "\n"))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                HStack(spacing: 6) {
                    if model.loading, !model.page.items.isEmpty {
                        ProgressView().controlSize(.small).accessibilityLabel("Finding Projects")
                    } else {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    }
                    TextField("Search Projects", text: query, prompt: Text("Search")).textFieldStyle(.plain)
                        .focused($searching)
                        .accessibilityLabel("Search Projects")
                        .accessibilityIdentifier("ProjectSearch")
                        .onSubmit { Task { await model.openFirstMatch() } }
                        .onExitCommand {
                            if model.filters.query.isEmpty {
                                searching = false
                            } else {
                                query.wrappedValue = ""
                            }
                        }
                    if !model.filters.query.isEmpty {
                        Button("Clear Search", systemImage: "xmark.circle.fill") { query.wrappedValue = "" }
                            .buttonStyle(.plain).labelStyle(.iconOnly)
                    }
                }
                .padding(7).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(
                    searching ? Color.accentColor : .clear,
                    lineWidth: 2
                ))
                Button(
                    "Filters",
                    systemImage: narrowed ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
                ) { showFilters.toggle() }
                    .labelStyle(.iconOnly).help("Filters").popover(isPresented: $showFilters) { FiltersPopover() }
                Menu {
                    ForEach(ProjectOrder.allCases, id: \.self) { key in
                        Button {
                            if key == .target {
                                model.descending = false
                            }
                            model.order = key
                            model.loadList(reset: true)
                        } label: {
                            if key == model.order {
                                Label(key.title, systemImage: "checkmark")
                            } else { Text(key.title) }
                        }
                    }
                    Divider()
                    Button(model.descending ? "Sort Ascending" : "Sort Descending") {
                        model.descending.toggle()
                        model.loadList(reset: true)
                    }
                } label: {
                    Label(model.order.title, systemImage: model.descending ? "arrow.down" : "arrow.up")
                }.fixedSize()
                    .help("Sort Projects · " + model.order.title)
                    .accessibilityLabel("Sort by " + model.order
                        .title + (model.descending ? ", descending" : ", ascending"))
            }
            HStack {
                Toggle("Search Notes & Prompts", isOn: Binding(get: { model.filters[flag: "deep"] }, set: {
                    model.filters[flag: "deep"] = $0
                    model.loadList(reset: true)
                })).font(.callout)
                if model.filters.hasMultipleWords {
                    Toggle("Exact Phrase", isOn: Binding(get: { !model.filters[flag: "words"] }, set: {
                        model.filters[flag: "words"] = !$0
                        model.loadList(reset: true)
                    })).font(.callout)
                        .help("Match these words together, in the order entered")
                }
                Spacer()
                Button("Save View…") {
                    model.edit(Draft(.filters, initial: ["filters": .object(model.filters.fields)]))
                }.buttonStyle(.link)
            }
            if hasChips {
                HStack {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            if model.destination == .archive && model.filters[flag: "favorite"] {
                                Button("Favorites", systemImage: "xmark") {
                                    model.filters[flag: "favorite"] = false
                                    model.loadList(reset: true)
                                }.controlSize(.small)
                            }
                            ForEach(WorkspaceOptions.dimensions, id: \.0) { key, title in
                                ForEach(model.filters[key], id: \.self) { value in
                                    Button(title + " · " + value, systemImage: "xmark") {
                                        model.filters.toggle(key, value)
                                        model.loadList(reset: true)
                                    }.controlSize(.small)
                                }
                            }
                        }
                    }.scrollIndicators(.hidden)
                    Button("Clear All") { model.navigate(model.destination) }.buttonStyle(.link)
                }
            }
        }.padding(14)
    }
}

private struct FiltersPopover: View {
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""

    private var search: String {
        term.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showsScope: Bool {
        search.isEmpty || "Workspace Archived Favorites".localizedCaseInsensitiveContains(search)
    }

    private var groups: [(String, String, [String])] {
        WorkspaceOptions.dimensions.compactMap { key, label in
            let items = uniqueLabels(model.options.values(key) + model.filters[key])
                .filter { search.isEmpty || (label + " " + $0).localizedCaseInsensitiveContains(search) }
            return items.isEmpty ? nil : (key, label, items)
        }
    }

    private func scope(_ key: String) -> Binding<Bool> {
        Binding(get: { model.filters[flag: key] }, set: { flag in
            var filters = model.filters
            filters[flag: key] = flag
            model.navigate(
                filters[flag: "archived"] ? .archive : filters[flag: "favorite"] ? .favorites : .projects,
                saved: filters
            )
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Filter Projects").font(.headline)
            TextField("Find a filter", text: $term).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Find a filter")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    let visible = groups
                    if !showsScope && visible.isEmpty {
                        Text("No matching filters.").foregroundStyle(.secondary).padding(.top, 12)
                        Button("Clear Search") { term = "" }.buttonStyle(.link)
                    }
                    if showsScope {
                        Text("Workspace").font(.headline).padding(.top, 8)
                        Toggle("Archived", isOn: scope("archived"))
                        Toggle("Favorites", isOn: scope("favorite"))
                    }
                    ForEach(visible, id: \.0) { key, label, items in
                        Text(label).font(.headline).padding(.top, 8)
                        if key == "target" {
                            Text("Excludes completed and cancelled projects. The next 7 days include today.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(
                                    horizontal: false,
                                    vertical: true
                                )
                        }
                        ForEach(items, id: \.self) { value in
                            Toggle(value, isOn: Binding(
                                get: { model.filters.includes(key, value) },
                                set: { _ in
                                    model.filters.toggle(key, value)
                                    model.loadList(reset: true)
                                }
                            )).lineLimit(2).help(value)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button("Clear All") {
                    term = ""
                    model.navigate(.projects)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.frame(width: 265, height: 410).padding(16)
    }
}

private struct PublishingQueue: View {
    @Environment(Workspace.self) private var model

    @FocusState private var searching: Bool

    private var channels: [String] {
        uniqueLabels([model.queueFilters.channel] + model.queue.map(\.release.channel))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let day = Day.string(context.date)
            let filtered = model.queueFilters.results(model.queue, day: day)
            VStack(spacing: 0) {
                controls(filtered.items, counts: filtered.counts)
                Divider()
                results(filtered.items, day: day)
            }
        }
        .onChange(of: model.focusSearch, initial: true) { _, value in
            if value > 0 {
                searching = true
                model.focusSearch = 0
            }
        }
    }

    private func controls(_ items: [QueueItem], counts: [ReleaseWindow: Int]) -> some View {
        @Bindable var model = model
        return VStack(spacing: 9) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search Releases", text: $model.queueFilters.query, prompt: Text("Find releases"))
                        .textFieldStyle(.plain).focused($searching)
                        .accessibilityLabel("Search Releases")
                        .help("Find a release by project, title, format, version, channel, state or visibility")
                        .onSubmit {
                            if let item = items.first {
                                model.select(item.release.project_id, release: item.id)
                            }
                        }
                }
                .padding(7)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(
                    searching ? Color.accentColor : .clear,
                    lineWidth: 2
                ))
                Text(items.count == 1 ? "1 release" : "\(items.count) releases")
                    .foregroundStyle(.secondary).font(.callout).monospacedDigit().fixedSize()
                if model.queueFilters != QueueFilters() {
                    Button("Clear") { model.queueFilters = QueueFilters() }
                        .help("Clear release search and filters")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    state
                    channel
                    visibility
                    schedule(counts)
                }.frame(minWidth: 548)
                VStack(spacing: 8) {
                    HStack {
                        state
                        schedule(counts)
                    }
                    HStack {
                        channel
                        visibility
                    }
                }
            }.labelsHidden()
        }.padding(12)
    }

    private var state: some View {
        @Bindable var model = model
        return Picker("Release State", selection: $model.queueFilters.state) {
            Text("All States").tag("")
            ForEach(ReleaseState.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
        }
    }

    private func schedule(_ counts: [ReleaseWindow: Int]) -> some View {
        @Bindable var model = model
        return Picker("Schedule", selection: $model.queueFilters.window) {
            ForEach(ReleaseWindow.allCases, id: \.self) { window in
                Text("\(window.rawValue) · \(counts[window, default: 0])").tag(window)
            }
        }.help(model.queueFilters.window.help)
    }

    private var channel: some View {
        @Bindable var model = model
        return Picker("Channel", selection: $model.queueFilters.channel) {
            Text("All Channels").tag("")
            ForEach(channels, id: \.self) { Text($0).tag($0) }
        }.help(model.queueFilters.channel.isEmpty ? "All Channels" : model.queueFilters.channel)
    }

    private var visibility: some View {
        @Bindable var model = model
        return Picker("Visibility", selection: $model.queueFilters.visibility) {
            Text("Any Visibility").tag("")
            ForEach(Visibility.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
        }
    }

    @ViewBuilder private func results(_ items: [QueueItem], day: String) -> some View {
        if model.refreshing && model.queue.isEmpty {
            ProgressView("Loading Releases…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.unavailable.contains(.releases) && model.queue.isEmpty {
            ContentUnavailableView("Queue Unavailable", systemImage: "wifi.exclamationmark",
                                   description: Text("Refresh to load your releases."))
        } else if model.queue.isEmpty {
            ContentUnavailableView {
                Label("No Releases Yet", systemImage: "paperplane")
            } description: {
                Text("Add a release from a project’s Releases section.")
            } actions: {
                Button("Open Projects") { model.navigate(.projects) }
            }
        } else if items.isEmpty {
            ContentUnavailableView("No Matching Releases", systemImage: "magnifyingglass",
                                   description: Text("Try a different search or clear the filters."))
        } else {
            List {
                if model.queueFilters.window != .all {
                    Section(model.queueFilters.window.rawValue) {
                        ForEach(items) { ReleaseRow(item: $0, today: day).listRowSeparator(.hidden) }
                    }
                } else {
                    ForEach(ReleaseState.allCases, id: \.self) { state in
                        let group = items.filter { $0.release.state == state }
                        if !group.isEmpty {
                            Section {
                                ForEach(group) { ReleaseRow(item: $0, today: day).listRowSeparator(.hidden) }
                            } header: {
                                HStack {
                                    StatusLabel(value: state.rawValue)
                                    Text(String(group.count)).foregroundStyle(.secondary).monospacedDigit()
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                }
            }.listStyle(.inset)
        }
    }
}

struct ReleaseRow: View {
    @Environment(Workspace.self) private var model
    @State private var hovering = false
    let item: QueueItem
    var scheduled = false
    var today = Day.string()
    private var overdue: Bool {
        release.isUpcoming && (release.planned_date.map { $0 < today } ?? false)
    }

    private var title: String {
        [release.label, release.format, release.version].compactMap { $0 }.joined(separator: "\u{00A0}· ")
    }

    private var release: Release {
        item.release
    }

    private var selected: Bool {
        model.selectedRelease == item.id
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                model.select(release.project_id, release: item.id)
            } label: {
                HStack(spacing: 11) {
                    if scheduled {
                        CalendarMark(day: release.displayDate, today: today)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).fontWeight(.semibold).lineLimit(2)
                        Text(item.projectName).foregroundStyle(.secondary).font(.callout).lineLimit(1)
                        HStack(spacing: 8) {
                            if scheduled || model.queueFilters.window != .all {
                                StatusLabel(value: release.state.rawValue)
                            }
                            Text(scheduled ? release.channel : release.channel + " · " + release.visibility
                                .rawValue)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if scheduled && overdue {
                                overdueLabel
                            }
                        }
                        if !scheduled, let destination = item.repositoryLink {
                            Label(destination, systemImage: "link")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if scheduled {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(Day.label(release.displayDate)).foregroundStyle(.secondary)
                                .font(.callout).monospacedDigit().fixedSize()
                            if overdue {
                                overdueLabel
                            }
                        }
                    }
                }.padding(.vertical, 11).padding(.horizontal, 8).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityIdentifier("Release-" + item.id.uuidString)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help([item.projectName, title, release.channel, Day.label(release.displayDate)]
                    .joined(separator: " · "))
            if !scheduled {
                Button("Edit Release…", systemImage: "pencil") { edit() }
                    .buttonStyle(.borderless).labelStyle(.iconOnly)
                    .help(editLabel).accessibilityLabel(editLabel).padding(.trailing, 8)
            }
        }
        .background(
            selected ? Color.accentColor.opacity(0.14) : hovering ? Color.secondary.opacity(0.075) : .clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Edit Release…", systemImage: "pencil") { edit() }
            if let url = webURL(item.resolvedURL) {
                Link(item.repositoryLink.map { "Open " + $0 } ?? "Open Release", destination: url)
            }
        }
    }

    private var overdueLabel: some View {
        Label("Overdue", systemImage: "exclamationmark.circle.fill").font(.caption.weight(.medium))
            .foregroundStyle(.primary, .orange).fixedSize()
    }

    private var editLabel: String {
        "Edit Release · " + title + " · " + item.projectName
    }

    private func edit() {
        var draft = Draft(release)
        draft.contextName = item.projectName
        model.edit(draft)
    }
}

private struct CalendarMark: View {
    let day: String?
    let today: String

    var body: some View {
        VStack(spacing: 1) {
            if let day, let date = Day.date(day) {
                Text(date.formatted(.dateTime.month(.abbreviated))).font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(date.formatted(.dateTime.day())).font(.title3.weight(.semibold)).monospacedDigit()
                if !Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) {
                    Text(date.formatted(.dateTime.year())).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "calendar").foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4).frame(width: 43).frame(minHeight: 43)
            .background(day == today ? Color.indigo.opacity(0.11) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.separator))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Day.label(day))
    }
}
