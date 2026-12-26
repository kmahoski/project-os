import Foundation

enum Value: Codable, Hashable, Sendable {
    case text(String), list([String]), bool(Bool), object([String: Value]), null

    // Swift strings compare canonically equivalent Unicode as equal. A draft
    // and its request receipt must track the exact UTF-8 supplied by the editor.
    static func == (lhs: Value, rhs: Value) -> Bool {
        switch (lhs, rhs) {
        case let (.text(a), .text(b)): a.utf8.elementsEqual(b.utf8)
        case let (.list(a), .list(b)): a.elementsEqual(b) { $0.utf8.elementsEqual($1.utf8) }
        case let (.object(a), .object(b)): a == b
        case let (.bool(a), .bool(b)): a == b
        case (.null, .null): true
        default: false
        }
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() {
            self = .null
        } else if let flag = try? box.decode(Bool.self) {
            self = .bool(flag)
        } else if let string = try? box.decode(String.self) {
            self = .text(string)
        } else if let strings = try? box.decode([String].self) {
            self = .list(strings)
        } else {
            self = .object(try box.decode([String: Value].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case let .bool(value): try box.encode(value)
        case let .text(value): try box.encode(value)
        case let .list(value): try box.encode(value)
        case let .object(value): try box.encode(value)
        }
    }

    var text: String {
        if case let .text(value) = self {
            return value
        }
        return ""
    }

    var list: [String] {
        if case let .list(values) = self {
            return values
        }
        return []
    }

    var isTrue: Bool {
        self == .bool(true)
    }

    static func optional(_ value: String?) -> Self {
        value.map(Self.text) ?? .null
    }
}

typealias Fields = [String: Value]

struct FilterSet: Hashable, Codable, Sendable {
    var fields: Fields = [:]

    init(_ values: Fields = [:]) {
        // The web client can serialize false flags and an empty search. They
        // don't narrow the result or warrant an active-filter indicator.
        fields = values.filter { ![.text(""), .bool(false), .list([])].contains($0.value) }
    }

    init(from decoder: Decoder) throws {
        try self.init(Fields(from: decoder))
    }

    func encode(to encoder: Encoder) throws {
        try fields.encode(to: encoder)
    }

    var query: String {
        get { fields["query"]?.text ?? "" }
        set {
            let wasMultiple = hasMultipleWords
            fields["query"] = newValue.isEmpty ? nil : .text(newValue)
            // Preserve literal saved views and an explicit Exact Phrase choice.
            if !hasMultipleWords {
                fields.removeValue(forKey: "words")
            } else if !wasMultiple {
                self[flag: "words"] = true
            }
        }
    }

    var hasMultipleWords: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isWhitespace)
    }

    subscript(flag key: String) -> Bool {
        get { fields[key]?.isTrue == true }
        set { fields[key] = newValue ? .bool(true) : nil }
    }

    subscript(_ key: String) -> [String] {
        get { fields[key]?.list ?? [] }
        set { fields[key] = newValue.isEmpty ? nil : .list(newValue) }
    }

    func includes(_ key: String, _ value: String) -> Bool {
        self[key].contains { $0.lowercased() == value.lowercased() }
    }

    mutating func toggle(_ key: String, _ value: String) {
        let remaining = self[key].filter { $0.lowercased() != value.lowercased() }
        if remaining.count != self[key].count {
            self[key] = remaining
            return
        }
        // Disjoint windows can be combined. A narrower choice replaces its parent.
        self[key] = remaining.filter { other in
            guard key == "target", other != "No target", value != "No target" else { return true }
            return value != "Open targets" && other != "Open targets" &&
                (value == "Overdue" || other == "Overdue")
        } + [value]
    }

    func sameCriteria(as other: FilterSet) -> Bool {
        func ordered(_ fields: Fields) -> Fields {
            fields.mapValues { value in
                if case let .list(values) = value {
                    return .list(values.sorted())
                }
                return value
            }
        }
        return ordered(fields) == ordered(other.fields)
    }

    var summary: String {
        let area = self[flag: "archived"] ? (self[flag: "favorite"] ? "Archived Favorites" : "Archive") :
            (self[flag: "favorite"] ? "Favorites" : "Projects")
        var lines = [area]
        if !query.isEmpty {
            let label = hasMultipleWords && !self[flag: "words"] ? "Exact Phrase" : "Search"
            lines.append(label + " · “" + query + "”")
        }
        if self[flag: "deep"] {
            lines.append("Search Notes & Prompts")
        }
        for (key, label) in WorkspaceOptions.dimensions where !self[key].isEmpty {
            lines.append(label + " · " + self[key].joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    var relativeTarget: Bool {
        self["target"].contains { ["Today", "Overdue", "Next 7 days"].contains($0) }
    }

    func forSearch(on day: String = Day.string()) -> FilterSet {
        guard relativeTarget else { return self }
        var request = self
        request.fields["_today"] = .text(day)
        return request
    }
}

struct WorkspaceOptions: Decodable, Sendable {
    var choices: [String: [String]] = [:]
    var saved_filters: [SavedFilter] = []
    var active = 0
    var favorites = 0
    var archived = 0

    static let dimensions = [
        ("status", "Status"), ("kind", "Kind"), ("priority", "Priority"), ("target", "Target Date"), (
            "client",
            "Client or Collection"
        ),
        ("categories", "Categories"), ("tags", "Tags"), ("ai_tools", "AI Tools"), ("models", "Models"),
        ("ides", "IDEs"), ("stack", "Stack"), ("platforms", "Platforms"), ("structure", "Repository Structure"),
        ("repository_visibility", "Repository Visibility"), ("publication", "Publication"), ("channel", "Channel"),
        ("state", "Release State"), ("visibility", "Release Visibility")
    ]

    func values(_ key: String) -> [String] {
        let base: [String] = switch key {
        case "status": WorkStatus.allCases.map(\.rawValue)
        case "kind": [
                "Software",
                "Research",
                "Knowledge Base",
                "Book",
                "Video",
                "Social Media",
                "Publishing System",
                "Other"
            ]
        case "priority": WorkPriority.allCases.map(\.rawValue)
        case "target": ["Open targets", "Overdue", "Today", "Next 7 days", "No target"]
        case "structure": RepositoryStructure.allCases.map(\.rawValue)
        case "visibility", "repository_visibility": Visibility.allCases.map(\.rawValue)
        case "publication": ["Live", "Public", "No Live Releases", "No Releases"]
        case "channel": [
                "GitHub",
                "Vercel",
                "App Store",
                "Amazon KDP",
                "YouTube",
                "LinkedIn",
                "Instagram",
                "TikTok",
                "X",
                "Bluesky"
            ]
        case "format": ["Kindle", "Paperback", "Hardcover", "Production", "Preview"]
        case "ai_tools": ["Codex CLI", "Claude Code", "ChatGPT", "Claude"]
        case "ides": ["VS Code", "Xcode", "Cursor", "Zed"]
        case "platforms": ["Web", "macOS", "iOS", "iPadOS", "Windows", "Linux", "Android"]
        case "state": ReleaseState.allCases.map(\.rawValue)
        default: []
        }
        return uniqueLabels((choices[key] ?? []) + base)
    }
}

func uniqueLabels(_ strings: [String]) -> [String] {
    var seen = Set<String>()
    return strings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
}

struct ProjectPage: Decodable, Sendable {
    let items: [Summary]
    let total: Int
}

struct HomeProjects: Sendable {
    let featured: Summary?
    let starred: [Summary]
    let others: [Summary]

    init(recent: [Summary], favorites: [Summary]) {
        let first = recent.first { [.inProgress, .draft, .planned].contains($0.project.status) } ?? recent.first
        featured = first
        starred = favorites.filter { $0.id != first?.id }
        let shown = Set(favorites.map(\.id))
        others = recent.filter { $0.id != first?.id && !shown.contains($0.id) }
    }
}

enum ProjectOrder: String, CaseIterable, Sendable {
    case activity, name, status, kind, stack, date, target, priority, publication

    var title: String {
        switch self {
        case .date: "Project Date"
        case .target: "Target Date"
        default: rawValue.capitalized
        }
    }

    // The table describes the sort. PostgreSQL applies it to the entire result
    // before pagination, including a stable UUID tie-break.
    var column: KeyPathComparator<Summary>? {
        switch self {
        case .activity: KeyPathComparator(\.project.last_activity_at)
        case .name: KeyPathComparator(\.project.name)
        case .status: KeyPathComparator(\.project.status.rawValue)
        case .kind: KeyPathComparator(\.kindLabel)
        case .stack: KeyPathComparator(\.stackLabel)
        case .publication: KeyPathComparator(\.live)
        case .date, .target, .priority: nil
        }
    }
}

struct Summary: Decodable, Identifiable, Hashable, Sendable {
    let project: Project
    let releaseCount, live, visible, ready, planned: Int
    var id: UUID {
        project.id
    }

    var kindLabel: String {
        project.kind ?? "—"
    }

    var stackLabel: String {
        project.stack.joined(separator: ", ")
    }

    enum Keys: String, CodingKey { case release_count, live_count, public_count, ready_count, planned_count }
    init(from decoder: Decoder) throws {
        project = try Project(from: decoder)
        let box = try decoder.container(keyedBy: Keys.self)
        releaseCount = try box.decode(Int.self, forKey: .release_count)
        live = try box.decode(Int.self, forKey: .live_count)
        visible = try box.decode(Int.self, forKey: .public_count)
        ready = try box.decode(Int.self, forKey: .ready_count)
        planned = try box.decode(Int.self, forKey: .planned_count)
    }

    var publication: String {
        if live > 0 {
            return "\(live) live" + (visible > 0 ? " · \(visible) public" : "")
        }
        if ready > 0 {
            return "\(ready) ready"
        }
        if planned > 0 {
            return "\(planned) planned"
        }
        return releaseCount > 0 ? "Retired" : "No releases"
    }
}

struct PromptInfo: Identifiable, Decodable, Hashable, Sendable {
    let id: UUID
    let version: Int
    let summary, tool: String?
    let created_at: String

    func matches(_ value: PromptVersion, in detail: Detail) -> Bool {
        value.id == id && value.version == version &&
            value.project_id == detail.id && value.owner_id == detail.project.owner_id
    }
}

// This search stays in the detail pane. PromptInfo has no body, even after
// a prompt has been viewed or copied.
struct HistorySearch {
    private let terms: [Substring]

    init(_ query: String, prompts: Bool = false) {
        let value = query.precomposedStringWithCanonicalMapping.lowercased()
        let normalized = prompts ? value.replacingOccurrences(
            of: #"\bversion\s+([0-9]+)\b"#, with: "v$1", options: .regularExpression
        ) : value
        terms = normalized.split(whereSeparator: \.isWhitespace)
    }

    func matches(_ note: Note) -> Bool {
        guard !terms.isEmpty else { return true }
        let text = [note.title, note.body, note.note_date, Day.label(note.note_date)]
            .compactMap { $0 }.joined(separator: " ").precomposedStringWithCanonicalMapping.lowercased()
        return terms.allSatisfy { text.contains($0) }
    }

    func matches(_ prompt: PromptInfo, current: Bool) -> Bool {
        guard !terms.isEmpty else { return true }
        let day = Day.event(prompt.created_at).map(Day.string)
        let text = [prompt.summary, prompt.tool, "version", current ? "current" : nil, day, Day.label(day)]
            .compactMap { $0 }.joined(separator: " ").precomposedStringWithCanonicalMapping.lowercased()
        return terms.allSatisfy { term in
            if term.hasPrefix("v"), term.count > 1, term.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) {
                return term == "v" + String(prompt.version)
            }
            return text.contains(term)
        }
    }
}

struct Detail: Decodable, Identifiable, Sendable {
    var id: UUID {
        project.id
    }

    let project: Project
    let notes: [Note]
    let prompts: [PromptInfo]
    let links: [ProjectLink]
    let repositories: [Repository]
    let releases: [Release]

    var upcoming: Release? {
        releases.filter(\.isUpcoming).min(by: Release.earlier)
    }

    func url(for release: Release) -> URL? {
        webURL(release.url ?? repositories.first(where: { $0.id == release.repository_id })?.url)
    }
}

extension Release {
    var isUpcoming: Bool {
        state == .ready || state == .planned
    }

    var displayDate: String? {
        isUpcoming ? planned_date : actual_date ?? planned_date
    }

    static func earlier(_ a: Release, _ b: Release) -> Bool {
        if let first = a.planned_date, let second = b.planned_date, first != second {
            return first < second
        }
        if (a.planned_date == nil) != (b.planned_date == nil) {
            return b.planned_date == nil
        }
        return a.id.uuidString < b.id.uuidString
    }
}

struct QueueItem: Decodable, Identifiable, Sendable {
    let release: Release
    let projectName: String
    let resolvedURL: String?
    let repositoryVisibility: Visibility?
    var repositoryLink: String? {
        guard release.url == nil, release.repository_id != nil, resolvedURL != nil else { return nil }
        if let repositoryVisibility {
            return repositoryVisibility.rawValue + " repository"
        }
        return "Repository link"
    }

    var id: UUID {
        release.id
    }

    func matches(_ terms: [Substring], includeProject: Bool = true) -> Bool {
        guard !terms.isEmpty else { return true }
        let r = release
        let text = [includeProject ? projectName : nil, r.label, r.channel, r.format, r.version, r.state.rawValue,
                    r.visibility.rawValue].compactMap { $0 }.joined(separator: " ").lowercased()
        return terms.allSatisfy { text.contains($0) }
    }

    enum Keys: String, CodingKey { case project_name, resolved_url, repository_visibility }
    init(from decoder: Decoder) throws {
        release = try Release(from: decoder)
        let box = try decoder.container(keyedBy: Keys.self)
        projectName = try box.decode(String.self, forKey: .project_name)
        resolvedURL = try box.decodeIfPresent(String.self, forKey: .resolved_url)
        repositoryVisibility = try box.decodeIfPresent(Visibility.self, forKey: .repository_visibility)
    }
}

enum ReleaseWindow: String, CaseIterable, Sendable {
    case all = "All dates"
    case upcoming = "Upcoming"
    case overdue = "Overdue"
    case today = "Today"
    case week = "Next 7 days"
    case unscheduled = "Undated"

    var help: String {
        switch self {
        case .all: "All releases, grouped by state"
        case .upcoming: "All planned and ready releases, earliest date first"
        case .overdue: "Unfinished releases planned before today"
        case .today: "Unfinished releases due today"
        case .week: "Unfinished releases due today or in the next six days"
        case .unscheduled: "Unfinished releases without a planned date"
        }
    }

    func includes(_ r: Release, day: String, end: String) -> Bool {
        if self == .all {
            return true
        }
        guard r.isUpcoming else { return false }
        switch self {
        case .all, .upcoming: return true
        case .today: return r.planned_date == day
        case .overdue: return r.planned_date.map { $0 < day } ?? false
        case .week: return r.planned_date.map { $0 >= day && $0 < end } ?? false
        case .unscheduled: return r.planned_date == nil
        }
    }
}

struct QueueResults {
    var items: [QueueItem] = []
    var counts: [ReleaseWindow: Int] = [:]
}

struct QueueFilters: Equatable, Sendable {
    var query = ""
    var channel = ""
    var visibility = ""
    var state = ""
    var window: ReleaseWindow = .all

    // Compute counts before applying the date window so the controls show
    // how many releases each alternative would reveal.
    func results(_ items: [QueueItem], day: String = Day.string()) -> QueueResults {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        let channel = self.channel.lowercased()
        let nextWeek = Day.date(day).flatMap {
            Calendar(identifier: .gregorian).date(byAdding: .day, value: 7, to: $0)
        }.map(Day.string) ?? day
        var result = QueueResults()
        for item in items {
            let r = item.release
            guard channel.isEmpty || r.channel.lowercased() == channel,
                  visibility.isEmpty || r.visibility.rawValue == visibility,
                  state.isEmpty || r.state.rawValue == state else { continue }
            guard item.matches(terms) else { continue }
            for date in ReleaseWindow.allCases where date.includes(r, day: day, end: nextWeek) {
                result.counts[date, default: 0] += 1
                if date == window {
                    result.items.append(item)
                }
            }
        }
        if window != .all {
            result.items.sort { Release.earlier($0.release, $1.release) }
        }
        return result
    }
}

enum Entity: String, Codable, Sendable {
    case projects, notes, prompts = "prompt_versions", links, repositories, releases, filters = "saved_filters"
}

struct Change: Encodable, Sendable, Identifiable {
    let kind: Entity
    let id: UUID
    let parent: UUID?
    let expected: Int
    let values: Fields
    let remove: Bool
    let requestID: UUID

    init(_ kind: Entity, id: UUID = UUID(), parent: UUID? = nil, expected: Int = 0,
         values: Fields, remove: Bool = false, requestID: UUID = UUID())
    {
        self.kind = kind
        self.id = id
        self.parent = parent
        self.expected = expected
        self.values = values
        self.remove = remove
        self.requestID = requestID
    }

    enum Keys: String, CodingKey { case p_kind, p_id, p_project_id, p_expected, p_values, p_delete, p_request_id }
    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Keys.self)
        try box.encode(kind, forKey: .p_kind)
        try box.encode(id, forKey: .p_id)
        try box.encode(parent, forKey: .p_project_id)
        try box.encode(expected, forKey: .p_expected)
        try box.encode(values, forKey: .p_values)
        try box.encode(remove, forKey: .p_delete)
        try box.encode(requestID, forKey: .p_request_id)
    }
}

func webURL(_ value: String?) -> URL? {
    guard let value, !value.contains("\\"), !value.contains(where: \.isWhitespace),
          value.range(
              of: #"(?i)^https?://(?:[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?|\[[a-f0-9:]+\])(?::[0-9]{1,5})?(?:[/?#]|$)"#,
              options: .regularExpression
          ) != nil,
          !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
          let url = URL(string: value, encodingInvalidCharacters: true),
          ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
          let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
          (1 ... 65535).contains(url.port ?? 443) else { return nil }
    return url
}

extension Project {
    func targetTiming(on day: String) -> String? {
        guard let target_date, status != .completed, status != .cancelled else { return nil }
        if target_date < day {
            return "Overdue"
        }
        return target_date == day ? "Today" : nil
    }
}

enum Day {
    static func string(_ date: Date = .now) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ string: String) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard string.count == 10, parts.count == 3 else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(
            year: parts[0],
            month: parts[1],
            day: parts[2],
            hour: 12
        )),
            self.string(date) == string else { return nil }
        return date
    }

    static func label(_ value: String?) -> String {
        guard let value, let date = date(value) else { return "Undated" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func event(_ value: String) -> Date? {
        (try? Date(
            value,
            strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)
                .timeZone(separator: .colon)
        ))
            ?? ISO8601DateFormatter().date(from: value)
    }

    static func activity(_ date: Date, now: Date = .now) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 {
            return "Just now"
        }
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        if minutes < 1440 {
            return "\(minutes / 60)h ago"
        }
        if minutes < 10080 {
            return "\(minutes / 1440)d ago"
        }
        if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
