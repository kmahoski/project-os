import SwiftUI

struct Editor: View {
    @Environment(Workspace.self) private var model
    @State var draft: Draft
    @State private var remote: Detail?
    @State private var choices: [String: MergeChoice] = [:]
    @State private var conflict: ServerValue?
    @State private var awaitingReview: PromptInfo?
    @State private var reviewID: UUID?
    @State private var retryCheck = 0
    @State private var checkFailed = false
    @State private var problem: String?
    @State private var missing: WorkspaceOptions?
    @State private var checking = false
    @State private var confirmDiscard = false
    @State private var confirmReload = false
    @State private var previewNote = false
    @FocusState private var firstField: Bool

    private struct ServerValue {
        let revision: Int
        let fields: Fields
        var updateConfirmed = false
    }

    private struct Check: Equatable {
        let refresh: Int
        let resumed: Bool
        let review: UUID?
        let retry: Int
    }

    private var compact: Bool {
        draft.capture || draft.kind == .filters
    }

    private var isPrompt: Bool {
        draft.kind == .prompts
    }

    private var cannotSubmit: Bool {
        model
            .saving || checking || (checkFailed && draft.resumedEditing) || conflict != nil || missing != nil ||
            awaitingReview != nil ||
            draft.needsRepositoryChoice(in: remote) ||
            (draft.changed.isEmpty && draft.expected > 0 && !isPrompt)
    }

    private var saveTitle: String {
        if model.saving {
            return "Saving…"
        }
        if problem != nil {
            return "Retry"
        }
        if draft.capture {
            return "Create Project"
        }
        if isPrompt {
            return "Save Version \(draft.expected + 1)"
        }
        return "Save"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if draft.capture {
                        Text("Only a name is required. Add more details later.").foregroundStyle(.secondary)
                    } else if let name = remote?.project.name ?? draft.contextName {
                        Text(name).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if model.saving || checking {
                    ProgressView().controlSize(.small)
                }
            }.padding(.horizontal, 22).padding(.vertical, 18)
            Divider()
            if let missing {
                Banner(text: "Removed on another device. Review this draft as a new record before saving.",
                       icon: "doc.on.doc")
                {
                    Button("Use as New " + draft.kind.label) {
                        guard let recovery = draft.recovered(in: remote, options: missing) else { return }
                        model.discard(draft)
                        model.failure = nil
                        model.edit(recovery)
                    }.disabled(checking || model.saving)
                }
            } else if let awaitingReview {
                Banner(
                    text: "A new prompt is available. Review it before merging your draft.",
                    icon: "text.quote"
                ) {
                    Button("Review Version \(awaitingReview.version)") { reviewID = awaitingReview.id }
                        .disabled(checking || model.saving)
                }
            } else if let conflict {
                conflictPanel(conflict)
            }
            if checkFailed {
                Banner(
                    text: "Couldn’t check for changes. Your draft is still here.",
                    icon: "wifi.exclamationmark"
                ) {
                    Button("Retry") { retryCheck += 1 }.disabled(checking || model.saving)
                }
            }
            if !model.online {
                Banner(
                    text: "Offline. Your draft stays here while you reconnect.",
                    icon: "wifi.slash"
                )
            }
            if compact {
                VStack(alignment: .leading, spacing: 13) {
                    TextField(draft.capture ? "Project Name" : "View Name", text: field("name"))
                        .textFieldStyle(.roundedBorder).controlSize(.large).focused($firstField)
                        .accessibilityIdentifier("RecordName")
                    if draft.capture {
                        datePicker("project_date", "Project Date")
                    } else {
                        if case let .object(fields) = draft.values["filters"] {
                            let updating = draft.expected > 0 && draft.changed["filters"] != nil
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    if updating, case let .object(saved) = draft.original["filters"] {
                                        criteria("Previously Saved", fields: saved)
                                    }
                                    criteria("Filters to Save", fields: fields)
                                }
                            }.frame(height: updating ? 184 : 102)
                        }
                        Text("These filters sync across devices. Sort order stays local.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }.padding(22).disabled(model.saving)
            } else {
                Form { fields }.formStyle(.grouped).disabled(model.saving)
            }
            if let problem {
                Banner(text: problem, icon: "exclamationmark.triangle")
            }
            Divider()
            HStack {
                if draft.unsaved {
                    Button("Keep Draft", systemImage: "tray.and.arrow.down") { model.keep(draft) }
                        .help("Keep this draft in memory until sign-out or quit.")
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(saveTitle) { Task { await submit() } }.keyboardShortcut(.defaultAction)
                    .disabled(cannotSubmit)
                    .accessibilityIdentifier("SaveRecord")
            }.padding(16).disabled(model.saving)
        }
        .frame(
            width: compact ? 442 : 566,
            height: compact ? nil : min(695, (NSScreen.main?.visibleFrame.height ?? 812) - 105)
        )
        .interactiveDismissDisabled(draft.unsaved || model.saving)
        .task(id: Check(refresh: model.refreshID, resumed: draft.resumedEditing,
                        review: reviewID, retry: retryCheck)) { await checkServer() }
        .onAppear {
            if compact {
                firstField = true
            }
        }
        .onChange(of: draft.request) { problem = nil }
        .onChange(of: draft.unsaved, initial: true) { _, unsaved in model.editorChanged = unsaved }
        .onDisappear { model.editorChanged = false }
        .confirmationDialog("Discard changes?", isPresented: $confirmDiscard) {
            Button("Discard Draft", role: .destructive) { model.discard(draft) }
            Button("Keep Draft") { model.keep(draft) }
            Button("Continue Editing", role: .cancel) {}
        } message: { Text("This draft hasn’t been saved to your workspace.") }
        .confirmationDialog("Replace your draft with the latest version?", isPresented: $confirmReload) {
            Button("Reload", role: .destructive) { merge(keep: false) }
        }
    }

    @ViewBuilder private var fields: some View {
        switch draft.kind {
        case .projects: projectFields
        case .notes:
            Section {
                TextField("Title", text: field("title"))
                datePicker("note_date", "Note Date")
            }
            Section {
                if previewNote {
                    if let body = draft.values["body"]?.text, !body.isEmpty {
                        MarkdownNote(bodyText: body).textSelection(.enabled)
                            .frame(maxWidth: .infinity, minHeight: 252, alignment: .topLeading)
                    } else {
                        Text("Write a note to see its formatted preview.")
                            .foregroundStyle(.secondary).frame(minHeight: 252, alignment: .top)
                    }
                } else {
                    PlainEditor(text: field("body"), label: "Markdown").frame(minHeight: 252)
                }
            } header: {
                HStack {
                    Text("Markdown")
                    Spacer()
                    Picker("Note Editor", selection: $previewNote) {
                        Text("Write").tag(false)
                        Text("Preview").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
        case .prompts:
            Section("Prompt Text") {
                PlainEditor(text: field("body"), label: "Prompt Text").frame(minHeight: 240)
            }
            Section {
                TextField("Change Summary", text: field("summary"))
                suggestion("tool", "Tool", using: "ai_tools")
            } footer: {
                Text("Saving creates version \(draft.expected + 1). Earlier versions remain unchanged.")
            }
        case .links:
            Section {
                TextField("Label", text: field("label"))
                picker("kind", "Type", LinkKind.allCases.map(\.rawValue))
                TextField("URL", text: field("url"), prompt: Text("https://"))
                if draft.values["kind"]?.text == "Conversation" {
                    Toggle("Original Ideation Thread", isOn: flag("original"))
                }
            } footer: { Text("Only one conversation can be the original thread.") }
        case .repositories:
            Section {
                TextField("Label", text: field("label"))
                TextField("Repository URL", text: field("url"), prompt: Text("https://"))
                TextField("Default Branch", text: field("default_branch"))
                picker("visibility", "Visibility", Visibility.allCases.map(\.rawValue))
                Toggle("Primary Repository", isOn: flag("is_primary"))
            } footer: { Text("Only one repository can be primary. Its visibility is separate from publication.") }
        case .releases:
            Section("Deliverable") {
                TextField("Label", text: field("label"))
                suggestion("channel", "Channel")
                suggestion("format", "Format or Environment")
                TextField("Version", text: field("version"))
            }
            Section("Publication") {
                picker("state", "Release State", ReleaseState.allCases.map(\.rawValue))
                picker("visibility", "Visibility", Visibility.allCases.map(\.rawValue))
                datePicker("planned_date", "Planned Date", optional: true)
                datePicker("actual_date", "Actual Date", optional: true)
            }
            Section {
                let repository = draft.linkedRepository(in: remote)
                let id = draft.values["repository_id"]?.text ?? ""
                Picker("Linked Repository", selection: field("repository_id")) {
                    if !id.isEmpty && repository == nil {
                        Text(draft.pending?.requestID == draft.request ? "Previous selection" :
                            checking ? "Checking repository…" : "Repository unavailable")
                            .tag(id).disabled(true)
                    }
                    Text("None").tag("")
                    ForEach(remote?.repositories ?? []) { repo in
                        Text(repo.label + " · " + repo.visibility.rawValue).tag(repo.id.uuidString)
                    }
                }
                if draft.needsRepositoryChoice(in: remote) && !checking {
                    Text("Choose another repository or remove this link to save your draft.")
                    Button("Unlink Repository") { draft.values["repository_id"] = .null }
                } else if let repository, repository.visibility != .public,
                          draft.values["visibility"]?.text == "Public",
                          (draft.values["url"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                          .isEmpty
                {
                    Text(
                        "This public release uses a repository marked \(repository.visibility.rawValue). Add a public release URL for readers. Repository access won’t change."
                    )
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                TextField(
                    "Release URL",
                    text: field("url"),
                    prompt: Text(repository == nil ? "Optional" : "Uses linked repository URL")
                )
            } footer: { Text("Records release information only. Nothing is published or deployed.") }
        case .filters: EmptyView()
        }
    }

    @ViewBuilder private var projectFields: some View {
        Picker("Section", selection: $draft.tab) {
            ForEach(EditTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
        switch draft.tab {
        case .overview:
            Section {
                TextField("Project Name", text: field("name"))
                TextField("Next Action", text: field("next_action"), axis: .vertical).lineLimit(1 ... 5)
                picker("status", "Status", WorkStatus.allCases.map(\.rawValue))
                picker("priority", "Priority", WorkPriority.allCases.map(\.rawValue))
                Toggle("Favorite", isOn: flag("favorite"))
            }
            Section {
                datePicker("project_date", "Project Date")
                datePicker("target_date", "Target Date", optional: true)
            }
            Section("Description") {
                TextEditor(text: field("description")).accessibilityLabel("Description").frame(minHeight: 76)
            }
        case .organization:
            Section {
                suggestion("kind", "Kind")
                suggestion("client", "Client or Collection")
                tokens("categories", "Categories")
                tokens("tags", "Tags")
            } footer: { Text("Choose existing values or separate new entries with commas.") }
        case .tools:
            Section {
                tokens("ai_tools", "AI Tools")
                tokens("models", "Models")
                tokens("ides", "IDEs or Editors")
            } header: { Text("Tools") }
            Section {
                tokens("stack", "Technology Stack")
                tokens("platforms", "Target Platforms")
                picker("structure", "Repository Structure", RepositoryStructure.allCases.map(\.rawValue))
            } footer: { Text("All fields are optional. Separate multiple entries with commas.") }
        }
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { draft.values[key]?.text ?? "" }, set: { text in
            draft.values[key] = text.isEmpty ? .null : .text(text)
            if draft.kind == .links && key == "kind" && text != "Conversation" {
                draft.values["original"] = .bool(false)
            }
        })
    }

    private func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { draft.values[key]?.isTrue == true }, set: { draft.values[key] = .bool($0) })
    }

    private func picker(_ key: String, _ title: String, _ choices: [String]) -> some View {
        Picker(title, selection: field(key)) {
            ForEach(choices, id: \.self) { Text($0).tag($0) }
        }
    }

    private func datePicker(_ key: String, _ title: String, optional: Bool = false) -> some View {
        HStack {
            let selected = Binding<Date>(get: { Day.date(draft.values[key]?.text ?? "") ?? Date() },
                                         set: { draft.values[key] = .text(Day.string($0)) })
            if optional && field(key).wrappedValue.isEmpty {
                Text(title)
                Spacer()
                Button("Add Date") { draft.values[key] = .text(Day.string()) }
                    .accessibilityLabel("Add " + title)
            } else {
                DatePicker(title, selection: selected, displayedComponents: .date)
                    .accessibilityLabel(title)
                if optional {
                    Button("Clear Date", systemImage: "xmark.circle") { draft.values[key] = .null }
                        .accessibilityLabel("Clear " + title)
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
        }
    }

    private func suggestion(_ key: String, _ title: String, using source: String? = nil) -> some View {
        SuggestedField(
            label: title,
            choices: model.options.values(source ?? key),
            value: field(key),
            multiple: false
        )
    }

    private func tokens(_ key: String, _ title: String) -> some View {
        SuggestedField(label: title, choices: model.options.values(key), value: Binding(
            get: { draft.values[key]?.list.joined(separator: ", ") ?? "" },
            set: { draft.values[key] = .list(uniqueLabels($0.components(separatedBy: ","))) }
        ), multiple: true)
    }

    private func criteria(_ title: String, fields: Fields) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.bold())
            Text(verbatim: FilterSet(fields).summary).font(.callout).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func fieldName(_ key: String) -> String {
        switch key {
        case "ides": "IDEs"
        case "url": "URL"
        case "ai_tools": "AI Tools"
        case "repository_id": "Linked Repository"
        default: key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func comparisonValue(_ value: Value, key: String) -> String {
        if key == "filters", case let .object(fields) = value {
            return FilterSet(fields).summary
        }
        if key == "repository_id", !value.text.isEmpty {
            return remote?.repositories.first { $0.id.uuidString == value.text }?.label ?? "Repository unavailable"
        }
        return value.display.isEmpty || value == .null ? "Empty" : value.display
    }

    private func conflictRow(_ row: ConflictField, revision: Int) -> some View {
        let key = row.id
        let name = fieldName(key)
        let choice = MergeChoice(revision: revision, local: row.local)
        let selected = choices[key] == choice
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.callout.bold())
                Spacer(minLength: 6)
                if row.overlap {
                    Toggle("Use saved value", isOn: Binding(
                        get: { selected },
                        set: { choices[key] = $0 ? choice : nil }
                    )).toggleStyle(.checkbox).font(.callout)
                        .accessibilityLabel("Use saved " + name)
                        .disabled(checking || checkFailed || model.saving)
                }
            }
            if row.overlap {
                HStack(alignment: .top, spacing: 8) {
                    comparison("Your draft", value: comparisonValue(row.local, key: key), keep: !selected)
                    comparison("Saved", value: comparisonValue(row.saved, key: key), keep: selected)
                }
            } else {
                Text(verbatim: comparisonValue(row.saved, key: key)).textSelection(.enabled)
            }
        }
    }

    private func comparison(_ title: String, value: String, keep: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            Text(verbatim: value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(7).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(keep ? Color.accentColor.opacity(0.09) : Color(nsColor: .textBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(keep ? Color.accentColor : Color.clear))
    }

    private func conflictPanel(_ server: ServerValue) -> some View {
        let confirmed = server
            .updateConfirmed ||
            (isPrompt ? remote?.prompts.contains { $0.id == draft.id } == true : draft.expected == 0 && draft
                .pending != nil)
        let rows = draft.reviewFields(server.fields, confirmed: confirmed)
        return VStack(alignment: .leading, spacing: 8) {
            Text("A Newer Version Is Available").font(.headline).accessibilityAddTraits(.isHeader)
            Text(confirmed
                ? "Your last save succeeded. Merge keeps the edits you made since then."
                : "Merge keeps your edits. Choose saved values below to replace individual fields.")
                .font(.callout)
            let count = rows.filter(\.overlap).count
            if count > 0 {
                Text(count == 1 ? "1 overlapping edit" : "\(count) overlapping edits").font(.callout.bold())
            }
            if !rows.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in conflictRow(row, revision: server.revision) }
                    }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 136)
            }
            HStack {
                Button("Reload") { confirmReload = true }
                Button("Merge Changes") { merge(keep: true) }
            }.disabled(checking || checkFailed || model.saving)
        }
        .padding(.horizontal, 20).padding(.vertical, 12).background(.orange.opacity(0.08))
    }

    private func merge(keep: Bool) {
        guard let conflict, !checking, !checkFailed else { return }
        let previous = draft
        let alreadySaved = isPrompt && remote?.prompts.contains(where: { $0.id == draft.id }) == true
        draft.rebase(on: conflict.fields, revision: conflict.revision, keepChanges: keep,
                     promptAlreadySaved: alreadySaved, updateConfirmed: conflict.updateConfirmed, choices: choices)
        choices.removeAll()
        if previous.id != draft.id {
            model.discard(previous)
            model.edit(draft)
        }
        self.conflict = nil
        reviewID = nil
        problem = nil
        model.failure = nil
    }

    private func checkServer() async {
        guard let service = model.api else { return }
        checkFailed = false
        if draft.pending?.requestID == draft.request {
            checking = false
            problem = "The last save wasn’t confirmed. Retry to check it without duplicating your work."
            return
        }
        checking = true
        defer {
            if !Task.isCancelled {
                checking = false
            }
        }
        do {
            if let id = draft.projectID {
                let updated = try await service.detail(id)
                guard !Task.isCancelled else { return }
                remote = updated
                if draft.needsRepositoryChoice(in: updated) && updated != nil && problem != nil {
                    if model.failure == problem {
                        model.failure = nil
                    }
                    problem = nil
                }
            }
            if isPrompt, let info = remote?.prompts.first, info.version != draft.expected {
                if info.id == draft.id, let submitted = draft.pending {
                    awaitingReview = nil
                    conflict = ServerValue(revision: info.version, fields: submitted.values)
                    return
                }
                if conflict?.revision == info.version {
                    return
                }
                conflict = nil
                awaitingReview = info
                guard reviewID == info.id else { return }
                let prompt = try await service.prompt(info.id)
                guard !Task.isCancelled, let remote, remote.prompts.first?.id == info.id else { return }
                guard remote.id == draft.projectID, remote.project.owner_id == model.account?.id,
                      info.matches(prompt, in: remote)
                else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                awaitingReview = nil
                conflict = ServerValue(revision: prompt.version, fields: [
                    "body": .text(prompt.body), "summary": .optional(prompt.summary),
                    "tool": .optional(prompt.tool)
                ])
            } else if !isPrompt && (draft.expected > 0 || draft.resumedEditing) {
                let options = draft.kind == .filters ? try await service.options() : model.options
                guard !Task.isCancelled else { return }
                missing = nil
                if let server = draft.current(in: remote, options: options) {
                    if server.revision != draft.expected {
                        var confirmed = false
                        if draft.expected > 0, let pending = draft.pending {
                            confirmed = try await service.writeConfirmed(pending)
                            guard !Task.isCancelled else { return }
                        }
                        conflict = ServerValue(
                            revision: server.revision,
                            fields: server.fields,
                            updateConfirmed: confirmed
                        )
                    }
                } else if draft.expected == 0 {
                    // The earlier insert is absent. It is safe to submit the revised draft.
                    conflict = nil
                } else if draft.kind == .filters || (draft.parent != nil && draft.parent == remote?.id) {
                    conflict = nil
                    problem = nil
                    missing = options
                } else {
                    problem = "This record no longer exists. Keep the draft to recover your text."
                }
            }
        } catch {
            if !Task.isCancelled {
                checkFailed = true
            }
        }
    }

    private func submit() async {
        guard !cannotSubmit else { return }
        problem = draft.validate()
        guard problem == nil else { return }
        let change = draft.message()
        if !(await model.save(change, editor: true)) {
            guard model.editing?.id == draft.id else { return }
            if model.unconfirmedRequest == change.requestID {
                draft.pending = change
            } else if draft.pending?.requestID == change.requestID {
                draft.pending = nil
            }
            problem = model.failure ?? "Couldn’t save. Retry when connected."
            retryCheck += 1
        }
    }

    private func close() {
        if draft.unsaved {
            confirmDiscard = true
        } else {
            model.discard(draft)
        }
    }
}

extension Value {
    var display: String {
        switch self {
        case let .text(v): v
        case let .list(v): v.joined(separator: ", ")
        case let .bool(v): v ? "Yes" : "No"
        case .null: "—"
        case let .object(v): v.sorted { $0.key < $1.key }.map { $0.key + " · " + $0.value.display }
            .joined(separator: "\n")
        }
    }
}

private struct SuggestedField: View {
    let label: String
    let choices: [String]
    @Binding var value: String
    let multiple: Bool
    @State private var raw: String = ""
    @FocusState private var focused: Bool
    private var matches: [String] {
        let prefix = (multiple ? raw.components(separatedBy: ",").last ?? "" : raw)
            .trimmingCharacters(in: .whitespaces)
        return choices.filter { prefix.isEmpty || $0.localizedCaseInsensitiveContains(prefix) }
    }

    var body: some View {
        LabeledContent(label) {
            VStack(alignment: .trailing, spacing: 5) {
                HStack {
                    TextField(
                        label,
                        text: $raw,
                        prompt: Text(multiple ? "Separate with commas" : "Type or choose"),
                        axis: .vertical
                    )
                    .labelsHidden().focused($focused).lineLimit(1 ... 5)
                    if !choices.isEmpty {
                        Menu {
                            ForEach(choices, id: \.self) { choice in
                                Button(choice) { choose(choice, replacing: false) }
                            }
                        } label: { Image(systemName: "chevron.down.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("Choose " + label)
                    }
                }
                if focused && !matches.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(matches.prefix(6), id: \.self) { choice in
                                Button(choice) { choose(choice, replacing: true) }.controlSize(.small)
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
            }
        }
        .onAppear { raw = value }
        .onChange(of: raw) {
            _, next in if value != next {
                value = next
            }
        }
        .onChange(of: value) {
            _, next in if !focused {
                raw = next
            }
        }
        .onChange(of: focused) {
            _, new in if !new {
                raw = value
            }
        }
    }

    private func choose(_ choice: String, replacing: Bool) {
        if multiple {
            var parts = raw.components(separatedBy: ",")
            if replacing && !parts.isEmpty {
                parts.removeLast()
            }
            raw = uniqueLabels(parts + [choice]).joined(separator: ", ")
        } else {
            raw = choice
        }
        value = raw
    }
}

// Disable automatic punctuation substitutions that alter code and prompt text.
struct PlainEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var binding: Binding<String>
        // AppKit registers text operations against internal undo targets. Keep
        // them separate from other controls and from this window's history.
        let history = UndoManager()
        weak var editor: NSTextView?

        func undoManager(for _: NSTextView) -> UndoManager? {
            history
        }

        init(_ binding: Binding<String>) {
            self.binding = binding
            super.init()
            let changes: [Notification.Name] = [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
            for event in changes {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(historyChanged(_:)), name: event, object: history
                )
            }
        }

        // Undo can change the AppKit storage without sending textDidChange.
        // Save and Copy read the binding, so synchronize it before returning.
        @objc private func historyChanged(_: Notification) {
            guard let editor, !editor.string.utf8.elementsEqual(binding.wrappedValue.utf8) else { return }
            binding.wrappedValue = editor.string
        }

        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? NSTextView {
                binding.wrappedValue = editor.string
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator($text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        context.coordinator.editor = editor
        editor.delegate = context.coordinator
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 6, height: 8)
        editor.setAccessibilityLabel(label)
        editor.string = text
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.binding = $text
        guard let editor = view.documentView as? NSTextView else { return }
        editor.isEditable = context.environment.isEnabled
        guard !editor.string.utf8.elementsEqual(text.utf8) else { return }
        editor.breakUndoCoalescing()
        editor.string = text
        // Reloading or changing scope must drop both undo and redo, including
        // entries registered against the text storage or AppKit helper objects.
        context.coordinator.history.removeAllActions()
    }
}
