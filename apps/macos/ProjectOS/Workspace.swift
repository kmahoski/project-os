import AppKit
import Foundation
import Network
import Observation

enum Destination: String, CaseIterable, Identifiable {
    case home = "Home", projects = "Projects", favorites = "Favorites", queue = "Publishing Queue", archive = "Archive"
    var id: Self {
        self
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .projects: "square.grid.2x2"
        case .favorites: "star"
        case .queue: "paperplane"
        case .archive: "archivebox"
        }
    }
}

enum DetailTab: String, CaseIterable, Identifiable {
    case resume = "Resume", overview = "Overview", tools = "Tools & Stack", prompts = "Prompts",
         notes = "Notes", links = "Links & Repos", releases = "Releases"
    var id: Self {
        self
    }

    var symbol: String {
        switch self {
        case .resume: "arrow.right.circle"
        case .overview: "doc.text"
        case .tools: "hammer"
        case .prompts: "text.quote"
        case .notes: "note.text"
        case .links: "link"
        case .releases: "paperplane"
        }
    }
}

struct PromptRequest: Identifiable {
    let id = UUID()
    let info: PromptInfo
    let copyOnly: Bool
}

struct PromptPreview: Identifiable {
    let value: PromptVersion
    var id: UUID {
        value.id
    }
}

@MainActor @Observable final class Workspace {
    let api: (any ProjectAPI)?
    var account: Account?
    var authenticating = true
    var signingIn = false
    var canRetrySession = false
    var authMessage: String?
    var online = true
    var destination = Destination.home
    var selected: UUID?
    var selectedRelease: UUID?
    var expandedProject = false
    var showingJump = false
    private var editAfterJump: Draft?
    var queueFilters = QueueFilters()
    var historyQuery = "" {
        didSet {
            if oldValue != historyQuery {
                clearPromptRequest()
            }
        }
    }

    var searchingHistory: Bool {
        guard let detail else { return false }
        return (tab == .notes && !detail.notes.isEmpty) || (tab == .prompts && !detail.prompts.isEmpty)
    }

    var searchLabel: String {
        if searchingHistory {
            return tab == .notes ? "Find Notes" : "Find Prompt Versions"
        }
        return destination == .queue ? "Find Releases" : "Find Projects"
    }

    var savedViewID: UUID?
    var savedView: SavedFilter? {
        guard let view = options.saved_filters.first(where: { $0.id == savedViewID }),
              view.filters.sameCriteria(as: filters) else { return nil }
        return view
    }

    var tab = DetailTab.resume {
        didSet {
            if tab != oldValue {
                historyQuery = ""
                clearPromptRequest()
            }
        }
    }

    var filters = FilterSet()
    var order = ProjectOrder.activity
    var descending = true
    var tableSort: [KeyPathComparator<Summary>] {
        get {
            guard var column = order.column else { return [] }
            column.order = descending ? .reverse : .forward
            return [column]
        }
        set {
            guard let first = newValue.first,
                  let key = ProjectOrder.allCases.first(where: { $0.column?.keyPath == first.keyPath }),
                  order != key || descending != (first.order == .reverse) else { return }
            order = key
            descending = first.order == .reverse
            loadList(reset: true)
        }
    }

    private struct ListRequest: Equatable {
        let filters: FilterSet
        let order: ProjectOrder
        let descending: Bool
        let offset: Int
        let day: String?
    }

    private var requested: ListRequest {
        ListRequest(
            filters: filters,
            order: order,
            descending: descending,
            offset: offset,
            day: filters.relativeTarget ? Day.string() : nil
        )
    }

    private var loaded: ListRequest?
    var replacingRows: Bool {
        loading && loaded != requested
    }

    var offset = 0
    private(set) var loadedOffset = 0
    var page = ProjectPage(items: [], total: 0)
    var options = WorkspaceOptions()
    var recent: [Summary] = []
    var favorites: [Summary] = []
    var targets: [Summary] = []
    var queue: [QueueItem] = []
    var detail: Detail?
    var loading = false
    var refreshing = false
    var opening = false
    var saving = false
    var status: String?
    var failure: String?
    var listFailure: String?
    enum Section: String {
        case options = "workspace settings", releases, recent = "recent projects", favorites, targets = "project targets"
    }

    private(set) var unavailable = Set<Section>()
    var refreshFailure: String?
    var detailFailure: String?
    var refreshID = 0
    var focusSearch = 0
    var focusHistory = 0
    var editing: Draft?
    var drafts: [Draft] = []
    var promptPreview: PromptPreview?
    @ObservationIgnored private var promptTask: Task<Void, Never>?
    private(set) var pendingPrompt: PromptRequest?
    private(set) var failedPrompt: PromptRequest?
    private(set) var promptFailure: String?

    func clearPromptRequest() {
        promptTask?.cancel()
        promptTask = nil
        pendingPrompt = nil
        failedPrompt = nil
        promptFailure = nil
    }

    // Review a single selection even if activation refreshes the underlying record.
    var handoff: Detail?
    var confirmation: ChangeConfirmation?
    var retry: Change?
    private(set) var unconfirmedRequest: UUID?
    var editorChanged = false
    var handoffChanged = false
    var hasUnsavedChanges: Bool {
        editorChanged || handoffChanged || !drafts.isEmpty
    }

    var showingSheet: Bool {
        editing != nil || promptPreview != nil || handoff != nil || showingJump || confirmation != nil
    }

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var pendingSearch: Task<Void, Never>?
    @ObservationIgnored private var clearMessage: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var selectionGeneration = 0
    @ObservationIgnored private var session = UUID()

    init(api: (any ProjectAPI)?) {
        self.api = api
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reconnect = !self.online && connected
                self.online = connected
                if reconnect {
                    if self.account != nil {
                        await self.refresh()
                    } else if self.canRetrySession {
                        await self.restore()
                    }
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "io.github.kmahoski.ProjectOS.Network"))
    }

    var isLibrary: Bool {
        [.projects, .favorites, .archive].contains(destination)
    }

    func start() async {
        if account == nil {
            await restore()
        } else {
            await refresh()
        }
        await api?.watchSignOut { [weak self] in await self?.clearPrivateState() }
    }

    func restore() async {
        guard !signingIn else { return }
        guard let api else {
            authenticating = false
            return
        }
        canRetrySession = false
        authMessage = nil
        authenticating = true
        let token = session
        do {
            let user = try await api.restore()
            if token == session {
                account = user
            }
        } catch {
            if token == session {
                canRetrySession = true
                authMessage = "Couldn’t restore your session. Check the connection and retry, or sign in again."
            }
        }
        authenticating = false
        if account != nil {
            await refresh()
        }
    }

    func login(_ email: String, _ password: String) async {
        guard let api, !authenticating, !signingIn else { return }
        signingIn = true
        defer { signingIn = false }
        canRetrySession = false
        authMessage = nil
        do {
            account = try await api.login(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
            await refresh()
        } catch {
            authMessage = "Couldn’t sign in. Check your account details and connection."
        }
    }

    func signOut() async {
        clearPrivateState()
        authenticating = true
        do { try await api?.logout() }
        catch { authMessage = "Cleared the local session. The server could not be reached to revoke it." }
        authenticating = false
    }

    private func clearPrivateState() {
        session = UUID()
        generation += 1
        selectionGeneration += 1
        pendingSearch?.cancel()
        clearMessage?.cancel()
        account = nil
        canRetrySession = false
        authMessage = nil
        unconfirmedRequest = nil
        options = WorkspaceOptions()
        destination = .home
        selected = nil
        selectedRelease = nil
        expandedProject = false
        showingJump = false
        editAfterJump = nil
        savedViewID = nil
        queueFilters = QueueFilters()
        order = .activity
        descending = true
        refreshing = false
        tab = .resume
        filters = FilterSet()
        loaded = nil
        unavailable = []
        page = ProjectPage(items: [], total: 0)
        recent = []
        favorites = []
        targets = []
        queue = []
        detail = nil
        offset = 0
        loadedOffset = 0
        drafts = []
        editing = nil
        handoff = nil
        promptPreview = nil
        clearPromptRequest()
        confirmation = nil
        editorChanged = false
        handoffChanged = false
        focusSearch = 0
        historyQuery = ""
        focusHistory = 0
        retry = nil
        status = nil
        failure = nil
        listFailure = nil
        refreshFailure = nil
        detailFailure = nil
        opening = false
        loading = false
        saving = false
    }

    func navigate(_ page: Destination, saved: FilterSet = FilterSet(), viewID: UUID? = nil) {
        destination = page
        if page == .queue {
            queueFilters = QueueFilters()
        }
        savedViewID = viewID
        filters = saved
        filters[flag: "archived"] = page == .archive
        filters[flag: "favorite"] = page == .favorites || (page == .archive && saved[flag: "favorite"])
        offset = 0
        if isLibrary {
            loadedOffset = 0
            loaded = nil
            listFailure = nil
            self.page = ProjectPage(items: [], total: 0)
        }
        select(nil)
        loadList()
    }

    func refreshRelativeTargets() {
        if isLibrary, filters.relativeTarget {
            loadList()
        }
    }

    func openTargets() {
        order = .target
        descending = false
        navigate(.projects, saved: FilterSet(["target": .list(["Open targets"])]))
    }

    func canUpdateFilters(_ view: SavedFilter) -> Bool {
        isLibrary && !filters.sameCriteria(as: view.filters) && !drafts.contains { $0.id == view.id }
    }

    func updateFilters(_ view: SavedFilter) {
        guard canUpdateFilters(view) else { return }
        var draft = Draft(view)
        draft.values["filters"] = .object(filters.fields)
        edit(draft)
    }

    func openView(_ view: SavedFilter) {
        let saved = view.filters
        if !saved["target"].isEmpty {
            order = .target
            descending = false
        }
        navigate(saved[flag: "archived"] ? .archive : saved[flag: "favorite"] ? .favorites : .projects,
                 saved: saved, viewID: view.id)
    }

    func jump(to release: QueueItem) {
        navigate(.queue)
        select(release.release.project_id, release: release.id)
    }

    // SwiftUI can present the editor only after the search sheet closes.
    func jump(to draft: Draft) {
        editAfterJump = draft
        showingJump = false
    }

    func jumpClosed() {
        defer { editAfterJump = nil }
        if let draft = editAfterJump, account != nil, !showingSheet {
            edit(draft)
        }
    }

    func jump(to item: Summary) {
        navigate(item.project.archived_at == nil ? .projects : .archive)
        select(item.id)
    }

    func search() {
        if searchingHistory {
            focusHistory += 1
            return
        }
        if !isLibrary && destination != .queue {
            navigate(.projects)
        }
        select(nil)
        focusSearch += 1
    }

    func loadList(reset: Bool = false, debounce: Bool = false) {
        pendingSearch?.cancel()
        generation += 1
        if reset {
            offset = 0
        }
        guard isLibrary, api != nil, account != nil else {
            loading = false
            pendingSearch = nil
            return
        }
        loading = true
        let target = generation
        let request = requested
        pendingSearch = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(220))
            }
            guard let api, account != nil, target == generation, !Task.isCancelled else { return }
            defer {
                if generation == target {
                    loading = false
                }
            }
            do {
                let result = try await api.projects(
                    request.filters,
                    sort: request.order.rawValue,
                    descending: request.descending,
                    offset: request.offset,
                    limit: 40
                )
                guard generation == target, !Task.isCancelled else { return }
                if result.items.isEmpty && offset > 0 && offset >= result.total {
                    offset = max(0, ((result.total - 1) / 40) * 40)
                    loadList()
                    return
                }
                loaded = request
                loadedOffset = request.offset
                page = result
                listFailure = nil
            } catch {
                if generation == target, !Task.isCancelled {
                    if loaded != request {
                        page = ProjectPage(items: [], total: 0)
                        loaded = nil
                    }
                    listFailure = api.describe(error)
                }
            }
        }
    }

    // Return can arrive while the search field is still debouncing. Wait for
    // the requested page instead of opening the previous query's first row.
    func openFirstMatch() async {
        let current = generation
        let currentSelection = selectionGeneration
        await pendingSearch?.value
        guard current == generation, currentSelection == selectionGeneration,
              isLibrary, listFailure == nil, !showingSheet, !Task.isCancelled,
              let first = page.items.first else { return }
        select(first.id)
    }

    func select(_ id: UUID?, release: UUID? = nil) {
        clearPromptRequest()
        selectedRelease = release
        if id == nil {
            expandedProject = false
        }
        if selected != id {
            tab = .resume
            detail = nil
        }
        if release != nil {
            tab = .releases
        }
        selected = id
        detailFailure = nil
        selectionGeneration += 1
        opening = id != nil
        if let id {
            Task { await open(id) }
        }
    }

    private func open(_ id: UUID?) async {
        guard let api, let id, selected == id, account != nil else { return }
        selectionGeneration += 1
        let version = selectionGeneration
        opening = true
        defer {
            if version == selectionGeneration {
                opening = false
            }
        }
        do {
            let result = try await api.detail(id)
            guard version == selectionGeneration, id == selected else { return }
            detail = result
            detailFailure = result == nil ? "This project is no longer available." : nil
        } catch {
            if version == selectionGeneration {
                detailFailure = api.describe(error)
            }
        }
    }

    func refresh(manual: Bool = false) async {
        guard let api, account != nil else { return }
        let token = session
        refreshID += 1
        let refresh = refreshID
        refreshing = true
        defer {
            if token == session && refresh == refreshID {
                refreshing = false
            }
        }
        loadList()
        let list = pendingSearch
        async let loadOptions = Self.read { try await api.options() }
        async let loadQueue = Self.read { try await api.queue() }
        async let active = Self.read {
            try await api.projects(FilterSet(), sort: "activity", descending: true, offset: 0, limit: 8)
        }
        async let starred = Self.read {
            try await api.projects(FilterSet(["favorite": .bool(true)]), sort: "activity", descending: true,
                                   offset: 0, limit: 5)
        }
        async let due = Self.read {
            try await api.projects(FilterSet(["target": .list(["Open targets"])]), sort: "target",
                                   descending: false, offset: 0, limit: 3)
        }
        async let openDetail: Void = open(selected)
        let (options, releases, recent, favorites, targets, _) = await (
            loadOptions,
            loadQueue,
            active,
            starred,
            due,
            openDetail
        )
        await list?.value
        guard token == session, refresh == refreshID, !Task.isCancelled else { return }
        updateSummary(options: options, releases: releases, recent: recent, favorites: favorites, targets: targets)
        if manual, listFailure == nil, detailFailure == nil, refreshFailure == nil {
            if retry == nil {
                failure = nil
            }
            announce("Workspace refreshed")
        }
    }

    private nonisolated static func read<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async -> Result<T, Error> {
        do { return try await .success(operation()) }
        catch { return .failure(error) }
    }

    // One failed request must not roll back successful, independent reads.
    func updateSummary(options: Result<WorkspaceOptions, Error>, releases: Result<[QueueItem], Error>,
                       recent: Result<ProjectPage, Error>, favorites: Result<ProjectPage, Error>, targets: Result<
                           ProjectPage,
                           Error
                       >)
    {
        var failed = [Section]()
        var firstError: Error?
        func apply<T>(_ result: Result<T, Error>, to section: Section, update: (T) -> Void) {
            switch result {
            case let .success(value): update(value)
            case let .failure(error):
                failed.append(section)
                if firstError == nil {
                    firstError = error
                }
            }
        }
        apply(options, to: .options) { self.options = $0 }
        apply(releases, to: .releases) { queue = $0 }
        apply(recent, to: .recent) { self.recent = $0.items }
        apply(favorites, to: .favorites) { self.favorites = $0.items }
        apply(targets, to: .targets) { self.targets = $0.items }
        unavailable = Set(failed)
        refreshFailure = firstError.map { error in
            "Couldn’t refresh " + failed.map(\.rawValue).joined(separator: ", ") + ". " +
                (api?.describe(error) ?? "Check your connection and retry.")
        }
    }

    func edit(_ draft: Draft) {
        clearPromptRequest()
        editing = drafts.first(where: { $0.id == draft.id }) ?? draft
    }

    func keep(_ draft: Draft) {
        var draft = draft
        if draft.parent == detail?.project.id {
            draft.contextName = detail?.project.name
        }
        drafts.removeAll { $0.id == draft.id }
        drafts.append(draft)
        editing = nil
    }

    func discard(_ draft: Draft) {
        drafts.removeAll { $0.id == draft.id }
        editing = nil
    }

    func confirmRemoval<T: Editable>(_ item: T) {
        let change = Change(
            T.kindOfRecord,
            id: item.id,
            parent: item.parentID,
            expected: item.revision,
            values: [:],
            remove: true
        )
        confirmation = ChangeConfirmation(change: change, recordName: ChangeConfirmation.label(for: item))
    }

    func updateProject(_ project: Project, _ values: Fields, confirm: Bool = false) {
        let change = Change(.projects, id: project.id, expected: project.revision, values: values)
        if confirm {
            confirmation = ChangeConfirmation(change: change, recordName: project.name)
        } else {
            Task { await save(change) }
        }
    }

    @discardableResult
    func save(_ change: Change, editor: Bool = false) async -> Bool {
        guard let api, !saving, account != nil else { return false }
        let token = session
        saving = true
        unconfirmedRequest = nil
        retry = nil
        failure = nil
        defer {
            if token == session {
                saving = false
            }
        }
        do {
            let id = try await api.write(change)
            guard token == session else { return false }
            if editor {
                drafts.removeAll { $0.id == id }
                editing = nil
            }
            if change.kind == .filters, isLibrary, case let .object(fields) = change.values["filters"],
               filters.sameCriteria(as: FilterSet(fields))
            {
                savedViewID = id
            }
            if change.kind == .projects && change.expected == 0 {
                destination = .projects
                savedViewID = nil
                filters = FilterSet()
                offset = 0
                selected = id
                selectedRelease = nil
                expandedProject = false
                tab = .resume
                detail = nil
            }
            announce(change.remove ? "Removed" : "Saved")
            await refresh()
            return true
        } catch {
            guard token == session else { return false }
            let message = api.describe(error)
            if (error as NSError).domain == NSURLErrorDomain {
                unconfirmedRequest = change.requestID
            }
            if api.isConflict(error) {
                await refresh()
            } else if !editor {
                retry = change
            }
            if token == session {
                failure = message
            }
            return false
        }
    }

    func announce(_ message: String) {
        status = message
        clearMessage?.cancel()
        clearMessage = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled {
                status = nil
            }
        }
    }

    @discardableResult
    func copy(_ text: String, message: String, to board: NSPasteboard = .general) -> Bool {
        guard account != nil else { return false }
        board.clearContents()
        if board.setString(text, forType: .string) {
            announce(message)
            return true
        }
        failure = "Couldn’t access the clipboard. Try again."
        return false
    }

    // Register the request synchronously with the button press. A tab switch,
    // editor or search change can cancel it even before its first suspension.
    @discardableResult
    func loadPrompt(_ info: PromptInfo, copyOnly: Bool) -> Task<Void, Never>? {
        guard let api, account != nil, !showingSheet,
              detail?.prompts.contains(where: { $0.id == info.id }) == true else { return nil }
        clearPromptRequest()
        let request = PromptRequest(info: info, copyOnly: copyOnly)
        pendingPrompt = request
        let task = Task {
            guard !Task.isCancelled, pendingPrompt?.id == request.id else { return }
            await finishPrompt(request, using: api)
        }
        promptTask = task
        return task
    }

    private func finishPrompt(_ request: PromptRequest, using api: any ProjectAPI) async {
        let info = request.info
        defer {
            if pendingPrompt?.id == request.id {
                pendingPrompt = nil
                promptTask = nil
            }
        }
        do {
            let value = try await api.prompt(info.id)
            // Another request, a different view, or signing out supersedes
            // this action. A late response must not replace the clipboard.
            guard pendingPrompt?.id == request.id, !Task.isCancelled, !showingSheet,
                  let detail, detail.id == selected, detail.project.owner_id == account?.id else { return }
            guard info.matches(value, in: detail) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if request.copyOnly {
                copy(value.body, message: "Prompt copied")
            } else {
                promptPreview = PromptPreview(value: value)
            }
        } catch {
            if pendingPrompt?.id == request.id, !Task.isCancelled, !showingSheet {
                failedPrompt = request
                promptFailure = api.describe(error)
            }
        }
    }
}
