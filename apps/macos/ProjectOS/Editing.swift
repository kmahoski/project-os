import Foundation

protocol Editable: Identifiable, Sendable where ID == UUID {
    var fields: Fields { get }
    var revision: Int { get }
    static var kindOfRecord: Entity { get }
    var parentID: UUID? { get }
}

extension Project: Editable {
    static var kindOfRecord: Entity {
        .projects
    }

    var parentID: UUID? {
        nil
    }

    var fields: Fields {
        [
            "name": .text(name), "project_date": .text(project_date), "status": .text(status.rawValue),
            "priority": .text(priority.rawValue), "favorite": .bool(favorite),
            "description": .optional(description),
            "kind": .optional(kind), "client": .optional(client), "next_action": .optional(next_action),
            "target_date": .optional(target_date), "categories": .list(categories), "tags": .list(tags),
            "structure": .text(structure.rawValue), "platforms": .list(platforms), "stack": .list(stack),
            "ai_tools": .list(ai_tools), "models": .list(models), "ides": .list(ides)
        ]
    }
}

extension Note: Editable {
    static var kindOfRecord: Entity {
        .notes
    }

    var parentID: UUID? {
        project_id
    }

    var fields: Fields {
        ["title": .optional(title), "body": .text(body), "note_date": .text(note_date)]
    }
}

extension ProjectLink: Editable {
    static var kindOfRecord: Entity {
        .links
    }

    var parentID: UUID? {
        project_id
    }

    var fields: Fields {
        [
            "label": .text(label),
            "url": .text(url),
            "kind": .text(kind.rawValue),
            "original": .bool(original)
        ]
    }
}

extension Repository: Editable {
    static var kindOfRecord: Entity {
        .repositories
    }

    var parentID: UUID? {
        project_id
    }

    var fields: Fields {
        ["label": .text(label), "url": .text(url), "is_primary": .bool(is_primary),
         "visibility": .text(visibility.rawValue), "default_branch": .optional(default_branch)]
    }
}

extension Release: Editable {
    static var kindOfRecord: Entity {
        .releases
    }

    var parentID: UUID? {
        project_id
    }

    var fields: Fields {
        ["label": .text(label), "url": .optional(url), "channel": .text(channel), "format": .optional(format),
         "visibility": .text(visibility.rawValue), "state": .text(state.rawValue), "version": .optional(version),
         "planned_date": .optional(planned_date), "actual_date": .optional(actual_date),
         "repository_id": .optional(repository_id?.uuidString)]
    }
}

extension SavedFilter: Editable {
    static var kindOfRecord: Entity {
        .filters
    }

    var parentID: UUID? {
        nil
    }

    var fields: Fields {
        ["name": .text(name), "filters": .object(filters.fields)]
    }
}

extension Entity {
    var label: String {
        switch self {
        case .projects: "Project"
        case .notes: "Note"
        case .prompts: "Prompt Version"
        case .links: "Link"
        case .repositories: "Repository"
        case .releases: "Release"
        case .filters: "View"
        }
    }

    var defaults: Fields {
        switch self {
        case .projects: ["name": .text(""), "project_date": .text(Day.string())]
        case .notes: ["title": .null, "body": .text(""), "note_date": .text(Day.string())]
        case .prompts: ["body": .text(""), "summary": .null, "tool": .null]
        case .links: [
                "label": .text(""),
                "url": .text(""),
                "kind": .text("Conversation"),
                "original": .bool(false)
            ]
        case .repositories: ["label": .text(""), "url": .text(""), "visibility": .text("Private"),
                             "is_primary": .bool(false), "default_branch": .null]
        case .releases: ["label": .text(""), "channel": .text(""), "state": .text("Planned"),
                         "visibility": .text("Private"), "format": .null, "url": .null,
                         "version": .null, "planned_date": .null, "actual_date": .null, "repository_id": .null]
        case .filters: ["name": .text(""), "filters": .object([:])]
        }
    }
}

enum EditTab: String, CaseIterable {
    case overview = "Overview", organization = "Organization", tools = "Tools & Stack"
}

struct ChangeConfirmation {
    let change: Change
    let recordName: String

    var action: String {
        change.remove ? "Remove " + change.kind.label : "Archive Project"
    }

    var message: String {
        if change.remove {
            return "“" + recordName + "” will be removed. This change can’t be undone."
        }
        return "“" + recordName + "” will move to Archive with all its history and releases. Restore it at any time."
    }

    static func label<T: Editable>(for item: T) -> String {
        let fields = item.fields
        let name = ["name", "label", "title", "note_date"].compactMap { fields[$0]?.text }
            .first { !$0.isEmpty } ?? T.kindOfRecord.label
        return [name, fields["format"]?.text, fields["version"]?.text].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Keep an individual choice scoped to the revision and text the user compared.
struct MergeChoice: Sendable, Equatable {
    let revision: Int
    let local: Value
}

struct ConflictField: Identifiable, Sendable {
    let id: String
    let saved: Value
    let local: Value
    let overlap: Bool
}

struct Draft: Identifiable, Sendable {
    let kind: Entity
    private(set) var id: UUID
    let parent: UUID?
    var expected: Int
    var tab: EditTab = .overview
    var request = UUID()
    var pending: Change?

    var resumedEditing: Bool {
        guard let pending else { return false }
        return pending.requestID != request
    }

    var contextName: String?
    var original: Fields
    var values: Fields {
        didSet {
            if values != oldValue {
                request = UUID()
            }
        }
    }

    var capture: Bool {
        kind == .projects && expected == 0
    }

    var changed: Fields {
        changes(since: original)
    }

    private func changes(since baseline: Fields) -> Fields {
        values.filter { key, value in
            // Empty text fields can emit an empty edit when they get focus.
            let before = baseline[key] == .text("") ? .null : baseline[key]
            let after = value == .text("") ? .null : value
            return before != after
        }
    }

    var unsaved: Bool {
        pending != nil || !changed.isEmpty
    }

    var title: String {
        (expected > 0 && kind != .prompts ? "Edit " : "New ") + kind.label
    }

    var sidebarTitle: String {
        for field in ["name", "title", "label"] {
            if let name = values[field]?.text.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
        }
        return contextName.map { kind.label + " · " + $0 } ?? title
    }

    var projectID: UUID? {
        kind == .projects && (!capture || pending != nil) ? id : parent
    }

    init(_ kind: Entity, in detail: Detail? = nil, initial: Fields = [:], changes: Fields = [:]) {
        self.kind = kind
        id = UUID()
        parent = detail?.project.id
        contextName = detail?.project.name
        expected = kind == .prompts ? detail?.prompts.first?.version ?? 0 : 0
        original = kind.defaults.merging(initial) { _, new in new }
        values = original.merging(changes) { _, new in new }
    }

    init<T: Editable>(_ item: T, tab: EditTab = .overview) {
        kind = T.kindOfRecord
        id = item.id
        parent = item.parentID
        expected = item.revision
        self.tab = tab
        original = item.fields
        values = item.fields
    }

    func linkedRepository(in detail: Detail?) -> Repository? {
        guard kind == .releases, let id = values["repository_id"]?.text else { return nil }
        return detail?.repositories.first { $0.id.uuidString == id }
    }

    func needsRepositoryChoice(in detail: Detail?) -> Bool {
        kind == .releases && !(values["repository_id"]?.text ?? "").isEmpty &&
            pending?.requestID != request && linkedRepository(in: detail) == nil
    }

    func validate() -> String? {
        if Handoff.containsCredential(.object(message().values)) {
            return "This looks like an API key or credential. Remove it before saving."
        }
        for key in ["name", "body", "channel", "label"] where values[key] != nil {
            if values[key]?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                return "Required text can’t be blank."
            }
        }
        if kind == .repositories || kind == .links || !(values["url"]?.text ?? "").isEmpty {
            if webURL(values["url"]?.text) == nil {
                return "Enter an http or https address without embedded credentials."
            }
        }
        return nil
    }

    /// Convert an orphaned child edit to a new, unsaved record only after
    /// explicit confirmation. Never reuse a deleted identifier or receipt.
    func recovered(in detail: Detail?, options: WorkspaceOptions) -> Draft? {
        guard expected > 0, kind != .projects, kind != .prompts,
              kind == .filters || (parent != nil && parent == detail?.id),
              current(in: detail, options: options) == nil else { return nil }
        var copy = Draft(kind, in: kind == .filters ? nil : detail, changes: values)
        if kind == .links, detail?.links.contains(where: \.original) == true {
            copy.values["original"] = .bool(false)
        }
        if kind == .repositories, detail?.repositories.contains(where: \.is_primary) == true {
            copy.values["is_primary"] = .bool(false)
        }
        if copy.needsRepositoryChoice(in: detail) {
            copy.values["repository_id"] = .null
        }
        return copy
    }

    func message() -> Change {
        Change(kind, id: id, parent: parent, expected: expected,
               values: expected > 0 && kind != .prompts ? changed : values, requestID: request)
    }

    private func mergeBase(confirmed: Bool) -> Fields {
        let saved = confirmed || (kind != .prompts && expected == 0)
        return saved ? original.merging(pending?.values ?? [:]) { _, value in value } : original
    }

    func reviewFields(_ server: Fields, confirmed: Bool) -> [ConflictField] {
        let base = mergeBase(confirmed: confirmed)
        let edited = changes(since: base)
        return server.compactMap { key, value -> ConflictField? in
            let before = base[key] == .text("") ? .null : base[key]
            let after = value == .text("") ? .null : value
            let initial = original[key] == .text("") ? .null : original[key]
            guard before != after || initial != after else { return nil }
            let local = values[key] ?? .null
            let overlap = before != after && edited[key] != nil && (local == .text("") ? .null : local) != after
            return ConflictField(id: key, saved: value, local: local, overlap: overlap)
        }.sorted { a, b in a.overlap == b.overlap ? a.id < b.id : a.overlap }
    }

    mutating func rebase(on server: Fields, revision: Int, keepChanges: Bool,
                         promptAlreadySaved: Bool = false, updateConfirmed: Bool = false,
                         choices: [String: MergeChoice] = [:])
    {
        let created = kind == .prompts ? promptAlreadySaved : expected == 0
        let baseline = mergeBase(confirmed: created || updateConfirmed)
        let edits: Fields = keepChanges ? changes(since: baseline).filter { key, value in
            server[key] == baseline[key] || choices[key] != MergeChoice(revision: revision, local: value)
        } : [:]
        if kind == .prompts && created {
            id = UUID()
        }
        pending = nil
        expected = revision
        original = kind == .prompts ? kind.defaults : server
        values = server.merging(edits) { _, draft in draft }
        if kind == .links, values["kind"] != .text("Conversation") {
            values["original"] = .bool(false)
        }
        request = UUID()
    }

    func current(in detail: Detail?, options: WorkspaceOptions) -> (fields: Fields, revision: Int)? {
        func snapshot<T: Editable>(_ item: T?) -> (Fields, Int)? {
            item.map { ($0.fields, $0.revision) }
        }
        switch kind {
        case .projects: return detail?.id == id ? snapshot(detail?.project) : nil
        case .notes: return snapshot(detail?.notes.first { $0.id == id })
        case .links: return snapshot(detail?.links.first { $0.id == id })
        case .repositories: return snapshot(detail?.repositories.first { $0.id == id })
        case .releases: return snapshot(detail?.releases.first { $0.id == id })
        case .filters: return snapshot(options.saved_filters.first { $0.id == id })
        case .prompts: return nil
        }
    }
}
