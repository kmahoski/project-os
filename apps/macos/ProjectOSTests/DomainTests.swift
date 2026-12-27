import AppKit
import XCTest
@testable import ProjectOS

enum Fixture {
    static func read<T: Decodable>(_ name: String, as: T.Type = T.self) throws -> T {
        let url = try XCTUnwrap(Bundle(for: DomainTests.self).url(
            forResource: name,
            withExtension: "json",
            subdirectory: "contracts"
        ))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }
}

@MainActor final class DomainTests: XCTestCase {
    func testRelativeTargetsNarrowAndStayRelative() throws {
        var choices = FilterSet(["target": .list(["Open targets"])])
        XCTAssertEqual(choices.forSearch(), choices)
        choices.toggle("target", "Today")
        XCTAssertEqual(choices["target"], ["Today"])
        XCTAssertEqual(choices.forSearch(on: "2024-02-29").fields["_today"], .text("2024-02-29"))
        XCTAssertEqual(choices.forSearch(on: "2024-03-01").fields["_today"], .text("2024-03-01"))
        XCTAssertNil(choices.fields["_today"])
        choices.toggle("target", "Overdue")
        choices.toggle("target", "Next 7 days")
        XCTAssertEqual(choices["target"], ["Overdue", "Next 7 days"])
        choices.toggle("target", "Open targets")
        XCTAssertEqual(choices["target"], ["Open targets"])
        choices.toggle("target", "No target")
        choices.toggle("target", "Overdue")
        XCTAssertEqual(choices["target"], ["No target", "Overdue"])
        let model = Workspace(api: nil)
        model.openTargets()
        XCTAssertEqual(model.order, .target)
        XCTAssertFalse(model.descending)
        XCTAssertEqual(model.filters["target"], ["Open targets"])
        XCTAssertEqual(model.destination, .projects)
    }

    func testHomeDeduplicationAndReleaseNavigation() throws {
        let detail: Detail = try Fixture.read("detail")
        let data = try JSONEncoder().encode(detail.project)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.merge([
            "release_count": 1,
            "ready_count": 1,
            "live_count": 0,
            "public_count": 0,
            "planned_count": 0
        ]) { first, _ in first }
        let project = try JSONDecoder().decode(Summary.self, from: JSONSerialization.data(withJSONObject: json))
        let home = HomeProjects(recent: [project], favorites: [project])
        XCTAssertEqual(home.featured, project)
        XCTAssertTrue(home.others.isEmpty && home.starred.isEmpty)
        let model = Workspace(api: nil)
        model.navigate(.queue)
        model.queueFilters = QueueFilters(query: "1.2", channel: "GitHub", visibility: "Private")
        model.select(project.id, release: detail.releases[0].id)
        XCTAssertEqual(model.tab, .releases)
        XCTAssertEqual(model.selectedRelease, detail.releases[0].id)
        model.expandedProject = true
        model.select(nil)
        XCTAssertFalse(model.expandedProject)
        XCTAssertNil(model.selectedRelease)
        model.search()
        XCTAssertEqual(model.destination, .queue)
        XCTAssertEqual(model.focusSearch, 1)
        XCTAssertEqual(model.queueFilters.channel, "GitHub")
        model.navigate(.queue)
        XCTAssertEqual(model.queueFilters, QueueFilters())
        model.showingJump = true
        model.jump(to: project)
        XCTAssertEqual(model.destination, .projects)
        XCTAssertEqual(model.tab, .resume)
    }

    func testJumpDefersTheEditorAndSignOutClearsPendingDrafts() async throws {
        let detail: Detail = try Fixture.read("detail")
        let draft = Draft(detail.project)
        let model = Workspace(api: nil)
        model.account = Account(id: detail.project.owner_id, email: "sample@example.test")
        model.showingJump = true
        model.jump(to: draft)
        XCTAssertFalse(model.showingJump)
        XCTAssertNil(model.editing)
        model.jumpClosed()
        XCTAssertEqual(model.editing?.id, draft.id)
        model.editing = nil
        model.showingJump = true
        model.jump(to: draft)
        await model.signOut()
        model.account = Account(id: UUID(), email: "other@example.test")
        model.jumpClosed()
        XCTAssertNil(model.editing)
    }

    func testQueueSearchCombinesMetadataAndLocalCalendarDays() throws {
        let detail: Detail = try Fixture.read("detail")
        let data = try JSONEncoder().encode(detail.releases[0])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["project_name"] = detail.project.name
        json["resolved_url"] = "https://example.org/hidden"
        func item() throws -> QueueItem {
            try JSONDecoder().decode(QueueItem.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let release = try item()
        let day = "2024-03-10"
        var filters = QueueFilters(
            query: "ATLAS  1.2 review preview",
            channel: "github",
            visibility: "Private",
            state: "Ready"
        )
        XCTAssertEqual(filters.results([release]).items.count, 1)
        let model = Workspace(api: nil)
        model.jump(to: release)
        XCTAssertEqual(model.destination, .queue)
        XCTAssertEqual(model.selected, detail.id)
        XCTAssertEqual(model.selectedRelease, release.id)
        XCTAssertEqual(model.tab, .releases)
        XCTAssertTrue(release.matches(["atlas"]))
        XCTAssertFalse(release.matches(["atlas"], includeProject: false))
        XCTAssertTrue(release.matches(["review", "1.2"], includeProject: false))
        XCTAssertEqual(release.repositoryLink, "Repository link")
        json["repository_visibility"] = "Private"
        XCTAssertEqual(try item().repositoryLink, "Private repository")
        json["url"] = "https://example.org/release"
        XCTAssertNil(try item().repositoryLink)
        filters.window = .today
        XCTAssertEqual(filters.results([release], day: day).items.count, 1)
        filters.window = .week
        XCTAssertEqual(filters.results([release], day: "2024-03-04").items.count, 1)
        XCTAssertTrue(filters.results([release], day: "2024-03-03").items.isEmpty)
        filters.window = .overdue
        XCTAssertTrue(filters.results([release], day: day).items.isEmpty)
        XCTAssertEqual(filters.results([release], day: "2024-03-11").items.count, 1)
        filters.state = ""
        for state in ["Live", "Retired"] {
            json["state"] = state
            XCTAssertTrue(try filters.results([item()], day: "2024-03-11").items.isEmpty)
        }
        json["state"] = "Planned"
        json["planned_date"] = nil
        XCTAssertTrue(try filters.results([item()]).items.isEmpty)
        filters.window = .unscheduled
        let untimed = try item()
        XCTAssertEqual(filters.results([untimed]).items.count, 1)
        filters.state = "Ready"
        XCTAssertTrue(filters.results([untimed]).items.isEmpty)
        filters.state = ""
        filters.window = .upcoming
        json["planned_date"] = "2024-03-11"
        let planned = try item()
        let result = filters.results([untimed, planned, release], day: day)
        XCTAssertEqual(result.items.map(\.release.planned_date), [day, "2024-03-11", nil])
        XCTAssertEqual(result.counts[.week], 2)
        XCTAssertEqual(result.counts[.unscheduled], 1)
        XCTAssertTrue(QueueFilters(query: "hidden").results([release]).items.isEmpty)
        XCTAssertTrue(QueueFilters(visibility: "Public").results([release]).items.isEmpty)
    }

    func testUnavailableReleaseLinkRequiresExplicitChoiceExceptForIdempotentRetry() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(detail.releases[0])
        XCTAssertTrue(draft.needsRepositoryChoice(in: nil))
        XCTAssertFalse(draft.needsRepositoryChoice(in: detail))
        XCTAssertEqual(draft.linkedRepository(in: detail)?.label, "Source")
        let removed = Detail(project: detail.project, notes: [], prompts: [], links: [], repositories: [],
                             releases: [])
        draft.values["label"] = .text("Revised")
        draft.pending = draft.message()
        XCTAssertFalse(draft.needsRepositoryChoice(in: removed))
        draft.values["version"] = .text("2.0")
        XCTAssertTrue(draft.needsRepositoryChoice(in: removed))
        draft.values["repository_id"] = .null
        XCTAssertFalse(draft.needsRepositoryChoice(in: removed))
        XCTAssertEqual(draft.changed["repository_id"], .null)
        XCTAssertEqual(draft.changed["label"], .text("Revised"))
    }

    func testRefreshKeepsLastGoodSectionsAndAppliesIndependentReads() {
        let model = Workspace(api: nil)
        let page = ProjectPage(items: [], total: 0)
        var options = WorkspaceOptions()
        options.active = 7
        let error = URLError(.timedOut)
        model.updateSummary(options: .success(options), releases: .failure(error),
                            recent: .success(page), favorites: .failure(error), targets: .success(page))
        XCTAssertEqual(model.options.active, 7)
        XCTAssertEqual(model.unavailable, [.releases, .favorites])
        XCTAssertTrue(model.refreshFailure?.contains("releases, favorites") == true)
        model.updateSummary(options: .failure(error), releases: .success([]),
                            recent: .success(page), favorites: .success(page), targets: .success(page))
        XCTAssertEqual(model.options.active, 7)
        XCTAssertEqual(model.unavailable, [.options])
        model.updateSummary(options: .success(WorkspaceOptions()), releases: .success([]),
                            recent: .success(page), favorites: .success(page), targets: .success(page))
        XCTAssertNil(model.refreshFailure)
        XCTAssertTrue(model.unavailable.isEmpty)
        XCTAssertEqual(model.options.active, 0)
    }

    func testReplacingSavedFiltersKeepsTheIdentityAndChecksForPeerEdits() throws {
        let detail: Detail = try Fixture.read("detail")
        let initial = FilterSet(["target": .list(["Today", "Overdue"])])
        let view = SavedFilter(id: UUID(), owner_id: detail.project.owner_id, name: "Follow up",
                               filters: initial, revision: 3, created_at: detail.project.created_at,
                               updated_at: detail.project.updated_at)
        let model = Workspace(api: nil)
        model.options.saved_filters = [view]
        XCTAssertFalse(model.canUpdateFilters(view))
        model.openView(view)
        model.filters["target"] = ["Overdue", "Today"]
        XCTAssertEqual(model.savedViewID, model.savedView?.id)
        XCTAssertFalse(model.canUpdateFilters(view))
        model.filters.query = "Local lookup"
        XCTAssertTrue(model.canUpdateFilters(view))
        XCTAssertNil(model.savedView)
        model.updateFilters(view)
        var draft = try XCTUnwrap(model.editing)
        XCTAssertEqual(draft.id, view.id)
        XCTAssertEqual(draft.message().expected, view.revision)
        XCTAssertEqual(draft.message().values, ["filters": .object(model.filters.fields)])
        XCTAssertTrue(model.filters.summary.contains("Search · “Local lookup”"))
        XCTAssertTrue(model.filters.summary.contains("Target Date · Overdue, Today"))
        let peer = ["name": Value.text(view.name), "filters": .object(["kind": .list(["Book"])])]
        let change = try XCTUnwrap(draft.reviewFields(peer, confirmed: false).first)
        XCTAssertEqual(change.id, "filters")
        XCTAssertTrue(change.overlap)
        draft.rebase(on: peer, revision: 4, keepChanges: true, choices: [
            "filters": MergeChoice(revision: 4, local: change.local)
        ])
        XCTAssertEqual(draft.values, peer)
        XCTAssertFalse(draft.unsaved)
        model.keep(draft)
        XCTAssertFalse(model.canUpdateFilters(view))
    }

    func testInactiveFilterFieldsDoNotChangeASavedView() throws {
        let value = Data(#"{"query":"","deep":false,"archived":false,"favorite":true,"tags":[]}"#.utf8)
        let filter = try JSONDecoder().decode(FilterSet.self, from: value)
        XCTAssertEqual(filter.fields, ["favorite": .bool(true)])
    }

    func testHistorySearchScopesToProjectAndUsesMetadataOnly() throws {
        struct Example: Decodable {
            let query: String
            let note, prompt: Bool
        }
        let examples: [Example] = try Fixture.read("history")
        let detail: Detail = try Fixture.read("detail")
        let note = try XCTUnwrap(detail.notes.first)
        let prompt = try XCTUnwrap(detail.prompts.first)
        for example in examples {
            XCTAssertEqual(HistorySearch(example.query).matches(note), example.note)
            XCTAssertEqual(
                HistorySearch(example.query, prompts: true).matches(prompt, current: true),
                example.prompt
            )
        }
        let older = PromptInfo(id: UUID(), version: 11, summary: "Café", tool: nil, created_at: prompt.created_at)
        XCTAssertTrue(HistorySearch("CAFE\u{301} v11", prompts: true).matches(older, current: false))
        XCTAssertFalse(HistorySearch("current", prompts: true).matches(older, current: false))
        XCTAssertFalse(HistorySearch("v1", prompts: true).matches(older, current: false))
        let model = Workspace(api: nil)
        model.select(detail.id)
        model.detail = detail
        model.tab = .notes
        model.historyQuery = "outline"
        model.search()
        XCTAssertEqual(model.focusHistory, 1)
        XCTAssertEqual(model.selected, detail.id)
        XCTAssertEqual(model.searchLabel, "Find Notes")
        model.tab = .prompts
        XCTAssertEqual(model.historyQuery, "")
        XCTAssertEqual(model.searchLabel, "Find Prompt Versions")
        model.historyQuery = "v1"
        model.select(nil)
        XCTAssertEqual(model.historyQuery, "")
    }

    func testContractsAndDateSemantics() throws {
        let detail: Detail = try Fixture.read("detail")
        let prompt: PromptVersion = try Fixture.read("prompt")
        XCTAssertEqual(prompt.project_id, detail.project.id)
        XCTAssertEqual(prompt.id, detail.prompts.first?.id)
        XCTAssertEqual(detail.project.status, .inProgress)
        XCTAssertEqual(detail.project.structure, .monorepo)
        XCTAssertNil(detail.project.target_date)
        XCTAssertNil(prompt.summary)
        let day = try XCTUnwrap(Day.date(detail.project.project_date))
        XCTAssertEqual(Day.string(day), "2024-02-29")
        XCTAssertNil(Day.date("2023-02-29"))
        XCTAssertNil(Day.date("2023-02-28T00:00:00Z"))
        XCTAssertNotNil(Day.event(detail.project.created_at))
        let time = try XCTUnwrap(Day.event(detail.project.updated_at))
        XCTAssertEqual(Day.activity(time, now: time.addingTimeInterval(725)), "12m ago")
        XCTAssertEqual(detail.upcoming?.state, .ready)
        XCTAssertEqual(detail.url(for: detail.releases[0])?.host, "example.org")
    }

    func testPasteGuardChecksOnlySubmittedFields() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(detail.project)
        let example = "Bearer " + String(repeating: "x", count: 24)
        draft.original["description"] = .text(example)
        draft.values = draft.original
        draft.values["next_action"] = .text("Review the chapter")
        XCTAssertNil(draft.validate())
        XCTAssertNil(draft.message().values["description"])
        draft.values["next_action"] = .text(example)
        XCTAssertNotNil(draft.validate())
    }

    func testComposedUnicodeChangesHaveAnIndependentReceipt() {
        var draft = Draft(.notes, initial: ["body": .text("Café")])
        let initial = draft.request
        draft.values["body"] = .text("Cafe\u{301}")
        XCTAssertNotEqual(initial, draft.request)
        XCTAssertEqual(draft.changed["body"], .text("Cafe\u{301}"))
        XCTAssertNotEqual(draft.changed["body"], .text("Café"))
    }

    func testQuickCaptureAndRetryIdentity() throws {
        var draft = Draft(.projects)
        draft.values["name"] = .null
        XCTAssertFalse(draft.unsaved)
        XCTAssertNotNil(draft.validate())
        draft.values["name"] = .text("  \n")
        XCTAssertNotNil(draft.validate())
        draft.values["name"] = .text(" A Title ")
        XCTAssertNil(draft.validate())
        let first = draft.message()
        let retry = draft.message()
        XCTAssertEqual(first.id, retry.id)
        XCTAssertEqual(first.requestID, retry.requestID)
        XCTAssertEqual(first.expected, 0)
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any]
        XCTAssertTrue(payload?["p_project_id"] is NSNull)
        draft.values["name"] = .text("A different title")
        XCTAssertNotEqual(first.requestID, draft.message().requestID)
    }

    func testMergeChoicesApplyOnlyToTheValuesReviewed() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(detail.project)
        draft.values["next_action"] = .text("Submitted")
        draft.values["client"] = .text("Submitted client")
        draft.pending = draft.message()
        draft.values["next_action"] = .null
        draft.values["name"] = .text("My name")
        var saved = detail.project.fields
        saved["next_action"] = .text("Updated action")
        saved["client"] = .text("New client")
        saved["name"] = .text("New shared name")
        let revision = draft.expected + 2
        let choices = ["next_action": MergeChoice(revision: revision, local: .null)]
        let fields = draft.reviewFields(saved, confirmed: true)
        XCTAssertEqual(fields.filter(\.overlap).map(\.id), ["name", "next_action"])
        var newer = draft
        newer.rebase(on: saved, revision: revision + 1, keepChanges: true, updateConfirmed: true, choices: choices)
        XCTAssertEqual(newer.values["next_action"], .null)
        var typed = draft
        typed.values["next_action"] = .text("After review")
        typed.rebase(on: saved, revision: revision, keepChanges: true, updateConfirmed: true, choices: choices)
        XCTAssertEqual(typed.values["next_action"], .text("After review"))
        draft.rebase(on: saved, revision: revision, keepChanges: true, updateConfirmed: true, choices: choices)
        XCTAssertEqual(draft.changed, ["name": .text("My name")])
    }

    func testSearchModesRespectExistingViewsAndFreshTerms() {
        var filters = FilterSet(["query": .text("One Two")])
        filters.query = "One Two Three"
        XCTAssertFalse(filters[flag: "words"])
        filters.query = "  One "
        XCTAssertFalse(filters.hasMultipleWords)
        filters.query = " One   C++ "
        XCTAssertTrue(filters[flag: "words"])
        filters.query = ""
        XCTAssertTrue(filters.fields.isEmpty)
    }

    func testMergeIsExplicitAndKeepsLocalFieldsOnly() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(detail.project)
        draft.values["next_action"] = .text("Mine")
        draft.tab = .tools
        var server = detail.project.fields
        server["next_action"] = .text("Theirs")
        server["name"] = .text("New name")
        let nextRevision = detail.project.revision + 1
        var discard = draft
        discard.rebase(on: server, revision: nextRevision, keepChanges: false)
        XCTAssertFalse(discard.unsaved)
        XCTAssertEqual(discard.values["next_action"], .text("Theirs"))
        let oldRequest = draft.request
        draft.rebase(on: server, revision: nextRevision, keepChanges: true)
        XCTAssertEqual(draft.values["name"], .text("New name"))
        XCTAssertNotEqual(draft.request, oldRequest)
        XCTAssertEqual(draft.message().expected, nextRevision)
        XCTAssertEqual(draft.message().values, ["next_action": .text("Mine")])
    }

    func testHostUsesItsOwnAppIdentity() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "io.github.kmahoski.ProjectOS.testhost")
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
            "Project OS Tests"
        )
    }

    func testPendingInsertMergesClearedFieldsAndPreservesNewServerText() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(.notes, in: detail, changes: ["title": .text("Remove me"), "body": .text("One")])
        draft.pending = draft.message()
        var latest = draft.values
        latest["body"] = .text("A later revision")
        draft.values["title"] = .null
        draft.rebase(on: latest, revision: 2, keepChanges: true)
        XCTAssertNil(draft.pending)
        XCTAssertEqual(draft.message().expected, 2)
        XCTAssertEqual(draft.changed, ["title": .null])
        XCTAssertEqual(draft.values["body"], latest["body"])
    }

    func testConfirmedUpdatePreservesClearsAndLaterEdits() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(detail.project)
        draft.values["next_action"] = .text("Submitted")
        draft.values["name"] = .text("First save")
        draft.pending = draft.message()
        draft.values = draft.original
        XCTAssertTrue(draft.unsaved)
        draft.values["name"] = .text("First save")
        var current = draft.original
        current["next_action"] = .text("Submitted")
        current["name"] = .text("Later editor")
        current["tags"] = .list(["Other"])
        var failed = draft
        failed.rebase(on: current, revision: draft.expected + 1, keepChanges: true)
        XCTAssertEqual(failed.changed, ["name": .text("First save")])
        let value = try XCTUnwrap(draft.original["next_action"])
        draft.rebase(on: current, revision: draft.expected + 2, keepChanges: true, updateConfirmed: true)
        XCTAssertEqual(draft.values["name"], .text("Later editor"))
        XCTAssertEqual(draft.values["tags"], .list(["Other"]))
        XCTAssertEqual(draft.changed, ["next_action": value])
        XCTAssertNil(draft.pending)
    }

    func testChangingLinkTypeCannotKeepAnOriginalFlagAfterMerge() throws {
        let detail: Detail = try Fixture.read("detail")
        var draft = Draft(try XCTUnwrap(detail.links.first))
        draft.original["original"] = .bool(false)
        draft.values = draft.original
        draft.values["kind"] = .text("Design")
        var current = draft.original
        current["original"] = .bool(true)
        draft.rebase(on: current, revision: draft.expected + 1, keepChanges: true)
        XCTAssertEqual(draft.values["kind"], .text("Design"))
        XCTAssertEqual(draft.values["original"], .bool(false))
    }

    func testChildRecoveryRequiresDeletionAndNamesTheRightRecord() throws {
        let detail: Detail = try Fixture.read("detail")
        let note = try XCTUnwrap(detail.notes.first)
        let draft = Draft(note)
        XCTAssertNil(draft.recovered(in: detail, options: WorkspaceOptions()))
        XCTAssertNil(draft.recovered(in: nil, options: WorkspaceOptions()))
        XCTAssertNil(Draft(detail.project).recovered(in: nil, options: WorkspaceOptions()))
        let model = Workspace(api: nil)
        let release = try XCTUnwrap(detail.releases.first)
        model.confirmRemoval(release)
        let pending = try XCTUnwrap(model.confirmation)
        XCTAssertEqual(pending.action, "Remove Release")
        XCTAssertTrue(pending.message.contains(release.label))
        XCTAssertEqual(pending.change.id, release.id)
        if let format = release.format {
            XCTAssertTrue(pending.message.contains(format))
        }
        model.updateProject(detail.project, ["archived": .bool(true)], confirm: true)
        XCTAssertEqual(model.confirmation?.action, "Archive Project")
        XCTAssertTrue(model.confirmation?.message.contains(detail.project.name) == true)
    }

    func testSharedFiltersAndLabels() throws {
        var filters = FilterSet()
        filters.query = "C#"
        filters[flag: "deep"] = true
        filters.toggle("ides", "Xcode")
        filters.toggle("stack", "C++")
        filters.toggle("stack", ".NET")
        let saved = try JSONEncoder().encode(filters)
        let decoded = try JSONDecoder().decode(FilterSet.self, from: saved)
        XCTAssertEqual(decoded, filters)
        XCTAssertTrue(filters.includes("ides", "xcode"))
        filters.toggle("ides", "XCODE")
        XCTAssertNil(filters.fields["ides"])
        XCTAssertEqual(
            uniqueLabels([" C++ ", "c++", ".NET", ".net", " C#", "", "Next.js"]),
            ["C++", ".NET", "C#", "Next.js"]
        )
    }

    func testColumnHeadersUseServerOrdering() throws {
        let model = Workspace(api: nil)
        XCTAssertEqual(model.tableSort.first?.keyPath, \Summary.project.last_activity_at)
        XCTAssertEqual(model.tableSort.first?.order, .reverse)
        let columns = ProjectOrder.allCases.compactMap(\.column)
        XCTAssertEqual(Set(columns.map(\.keyPath)).count, 6)
        for key in ProjectOrder.allCases {
            guard var column = key.column else {
                XCTAssertTrue([.priority, .date, .target].contains(key))
                continue
            }
            for direction in [SortOrder.forward, .reverse] {
                model.offset = 80
                column.order = direction
                model.tableSort = [column]
                XCTAssertEqual(model.order, key)
                XCTAssertEqual(model.descending, direction == .reverse)
                XCTAssertEqual(model.offset, 0)
                XCTAssertEqual(model.tableSort.first?.keyPath, column.keyPath)
            }
        }
        model.order = .priority
        XCTAssertTrue(model.tableSort.isEmpty)
    }

    func testPreviewDefaultsAndScope() throws {
        let detail: Detail = try Fixture.read("detail")
        let prompt: PromptVersion = try Fixture.read("prompt")
        let preview = Handoff.text(detail, prompt: prompt)
        XCTAssertFalse(preview.contains("Прва"))
        XCTAssertFalse(preview.contains("example.org"))
        XCTAssertFalse(preview.contains("Private finding"))
        XCTAssertTrue(preview.contains("Write the baseline."))
        let notes = Handoff.text(detail, scope: .init(notes: true), prompt: prompt)
        XCTAssertTrue(notes.contains("Private finding"))
        XCTAssertFalse(notes.contains("Прва"))
        let expanded = Handoff.text(
            detail,
            scope: .init(notes: true, prompt: true, links: true),
            prompt: prompt
        )
        XCTAssertTrue(expanded.contains("Прва") && expanded.contains("https://example.org/chat"))
        for links in [true, false] {
            for value in ["file:///test/hidden", "/Users/hidden", "~/hidden", "C:\\hidden",
                          "password=hidden", "https://example.org/page?token=hidden",
                          "https://hidden@secret.test"]
            {
                XCTAssertFalse(Handoff.redact(value, links: links).contains("hidden"))
            }
        }
    }

    func testHandoffRejectsLateOrUnselectedPromptVersions() throws {
        let original: Detail = try Fixture.read("detail")
        let first: PromptVersion = try Fixture.read("prompt")
        let newer = PromptInfo(id: UUID(), version: 2, summary: nil, tool: nil, created_at: first.created_at)
        let detail = Detail(project: original.project, notes: [], prompts: [newer] + original.prompts,
                            links: [], repositories: [], releases: [])
        var scope = HandoffScope()
        XCTAssertNil(scope.selectedPrompt(in: detail))
        scope.prompt = true
        XCTAssertEqual(scope.selectedPrompt(in: detail)?.id, newer.id)
        XCTAssertFalse(Handoff.text(detail, scope: scope, prompt: first).contains("Прва"))
        scope.promptID = first.id
        XCTAssertTrue(scope.matches(first, in: detail))
        XCTAssertTrue(Handoff.text(detail, scope: scope, prompt: first)
            .contains("Master Prompt · Version 1\n  Прва"))
        let other = PromptVersion(
            id: first.id,
            owner_id: first.owner_id,
            project_id: UUID(),
            version: first.version,
            body: first.body,
            summary: nil,
            tool: nil,
            created_at: first.created_at
        )
        XCTAssertFalse(scope.matches(other, in: detail))
        scope.promptID = UUID()
        XCTAssertNil(scope.selectedPrompt(in: detail))
        XCTAssertFalse(scope.matches(first, in: detail))
        scope.promptID = first.id
        scope.prompt = false
        XCTAssertFalse(Handoff.text(detail, scope: scope, prompt: first).contains("Прва"))
    }

    func testHandoffOnlyIncludesChosenNote() throws {
        let detail: Detail = try Fixture.read("detail")
        let latest = try XCTUnwrap(detail.notes.first)
        let older = Note(id: UUID(), owner_id: latest.owner_id, project_id: latest.project_id, title: nil,
                         body: "Older text", note_date: "2024-01-01", revision: 1, created_at: latest.created_at,
                         updated_at: latest.updated_at)
        let notes = [latest, older]
        var scope = HandoffScope(notes: true)
        XCTAssertEqual(scope.includedNotes(notes), [latest])
        scope.selection = .single(older.id)
        XCTAssertEqual(scope.includedNotes(notes), [older])
        scope.selection = .single(UUID())
        XCTAssertEqual(scope.includedNotes(notes), [])
        scope.selection = .all
        XCTAssertEqual(scope.includedNotes(notes), notes)
        scope.notes = false
        XCTAssertEqual(scope.includedNotes(notes), [])
    }

    func testSharedHandoffPrivacy() throws {
        struct Example: Decodable {
            let input: String
            let hidden: String
            let shared: String
        }
        let examples: [Example] = try Fixture.read("privacy")
        for item in examples {
            XCTAssertEqual(Handoff.redact(item.input, links: false), item.hidden)
            XCTAssertEqual(Handoff.redact(item.input, links: true), item.shared)
        }
        XCTAssertTrue(Handoff.containsCredential(.text("postgresql://sample:sample@localhost/test")))
    }

    func testMarkdownFencesAndURLs() throws {
        let detail: Detail = try Fixture.read("detail")
        let blocks = MarkdownNote.blocks(detail.notes[0].body)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertTrue(blocks[1].style == .code && blocks[1].text.contains("π"))
        for value in ["file:///tmp/example", "javascript:alert(1)", "data:text/html,Hi", "//example.org",
                      "https://user:pass@example.org", "https://@example.org", "https://example.org:",
                      "http://foo\\bar",
                      "https://no spaces.test",
                      "https://example.org:70000", "https://example.org:0"]
        {
            XCTAssertNil(webURL(value))
        }
        XCTAssertNotNil(webURL("https://example.org/path?q=1"))
        XCTAssertNotNil(webURL("https://example.org/Пример/β?q=private"))
        XCTAssertNil(webURL("https://example.org/\u{0000}private"))
    }

    func testNativeNoteFormattingAndPrivacy() throws {
        let lines = ["## Example", "- [x] Inspected", "- [ ] Pending", "1. Read", "* Next",
                     "> Observe", "---", "First", "Second", "~~~~text", "~~~", "  let π = 3.14", "~~~~"]
        let blocks = MarkdownNote.blocks(lines.joined(separator: "\r\n"))
        XCTAssertEqual(blocks.map(\.style), [.heading(2), .task(true), .task(false), .item("1."),
                                             .item("•"), .quote, .divider, .paragraph, .code])
        XCTAssertEqual(blocks[7].text, "First\nSecond")
        XCTAssertEqual(blocks[8].text, "~~~\n  let π = 3.14")
        let links = MarkdownNote.inline(
            "[Read](https://example.org/read) ![Photo](https://example.org/image.png) " +
                "[Unsafe](javascript:alert(1)) [File](file:///tmp/synthetic)"
        )
        XCTAssertEqual(String(links.characters), "Read Photo Unsafe File")
        XCTAssertTrue(links.runs.allSatisfy { $0.imageURL == nil })
        XCTAssertEqual(links.runs.compactMap { $0.link?.absoluteString }, ["https://example.org/read"])
    }

    func testCredentialsAreRejectedBeforeTransport() {
        let synthetic = String(repeating: "x", count: 24)
        for prefix in [
            "sk-",
            "sb_secret_",
            "github_pat_",
            "ghp_",
            "sk_live_",
            "apiKey = ",
            "refresh_token=",
            "SECRET_ACCESS_KEY=",
            "Bearer "
        ] {
            let value = prefix + synthetic
            let draft = Draft(.notes, changes: ["body": .text(value)])
            XCTAssertNotNil(draft.validate())
            XCTAssertTrue(Handoff.containsCredential(.object(["example": .list([value])])))
            XCTAssertFalse(Handoff.redact(value, links: true).contains(synthetic))
        }
        let placeholder = Draft(.notes, changes: ["body": .text("api_key=replace_me")])
        XCTAssertNil(placeholder.validate())
    }

    func testExactCopyUsesPrivateTestPasteboard() throws {
        let prompt: PromptVersion = try Fixture.read("prompt")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = Workspace(api: nil)
        model.account = Account(id: prompt.owner_id, email: "sample@example.test")
        model.copy(prompt.body, message: "Copied", to: board)
        let copied = try XCTUnwrap(board.string(forType: .string))
        XCTAssertTrue(copied.utf8.elementsEqual(prompt.body.utf8))
        XCTAssertTrue(copied.hasPrefix("  ") && copied.hasSuffix("\n"))
    }

    func testFolderDataNeverCrossesScopeOrInstallation() throws {
        let detail: Detail = try Fixture.read("detail")
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:57321"))
        let p = detail.project
        let scope = FolderScope(endpoint: base, owner: p.owner_id, project: p.id)
        let first = "ProjectOS-test-" + UUID().uuidString
        let other = "ProjectOS-test-" + UUID().uuidString
        let original = try XCTUnwrap(UserDefaults(suiteName: first))
        let fresh = try XCTUnwrap(UserDefaults(suiteName: other))
        defer {
            original.removePersistentDomain(forName: first)
            fresh.removePersistentDomain(forName: other)
        }
        original.set(Data("synthetic".utf8), forKey: scope.key)
        let linked = FolderAccess(scope: scope, defaults: original)
        XCTAssertTrue(linked.isLinked)
        XCTAssertFalse(FolderAccess(scope: scope, defaults: fresh).isLinked)
        for different in [
            FolderScope(endpoint: base, owner: UUID(), project: p.id),
            FolderScope(endpoint: base, owner: p.owner_id, project: UUID()),
            FolderScope(endpoint: base.appendingPathComponent("alternate"), owner: p.owner_id, project: p.id)
        ] {
            XCTAssertFalse(FolderAccess(scope: different, defaults: original).isLinked)
        }
        linked.unlink()
        XCTAssertFalse(linked.isLinked)
        let payload = try JSONEncoder().encode(Draft(p).message())
        XCTAssertFalse(String(decoding: payload, as: UTF8.self).contains("bookmark"))
    }

    func testRecoveryFileRequiresACompleteBoundedExport() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("backup.json")
        XCTAssertThrowsError(try RecoveryFile.read(folder))
        for invalid in ["", "{}", "[]", "invalid JSON", "{\"schema_version\":2}"] {
            try Data(invalid.utf8).write(to: url)
            XCTAssertThrowsError(try RecoveryFile.read(url))
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(RecoveryFile.limit + 1))
        try handle.close()
        XCTAssertThrowsError(try RecoveryFile.read(url))
        let fixture = try XCTUnwrap(Bundle(for: DomainTests.self).url(
            forResource: "recovery", withExtension: "json", subdirectory: "contracts"
        ))
        let source = try String(contentsOf: fixture, encoding: .utf8)
        XCTAssertEqual(try RecoveryFile.read(fixture), source)
        let unsafe = source.replacingOccurrences(
            of: "Observatory Atlas",
            with: "password=" + String(repeating: "z", count: 24)
        )
        try Data(unsafe.utf8).write(to: url)
        XCTAssertThrowsError(try RecoveryFile.read(url)) { error in
            XCTAssertEqual(error as? RecoveryError, .invalid)
        }
        // Replacing a rejected file should not require selecting a different path.
        try Data(source.utf8).write(to: url, options: .atomic)
        XCTAssertEqual(try RecoveryFile.read(url), source)
    }

    func testRealBookmarkResolutionAndRecovery() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent("Folder • Sample", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = "marker.txt"
        let marker = Data("Fictional contents".utf8)
        try marker.write(to: folder.appendingPathComponent(file))

        let name = "ProjectOS-test-" + UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { storage.removePersistentDomain(forName: name) }
        let endpoint = try XCTUnwrap(URL(string: "http://127.0.0.1:57321"))
        let scope = FolderScope(endpoint: endpoint, owner: UUID(), project: UUID())
        let initial = FolderAccess(scope: scope, defaults: storage)
        XCTAssertThrowsError(try initial.remember(folder.appendingPathComponent(file)))
        try initial.remember(folder)

        // A second installation can link the same account and project to its own directory.
        let secondName = "ProjectOS-test-" + UUID().uuidString
        let secondStore = try XCTUnwrap(UserDefaults(suiteName: secondName))
        defer { secondStore.removePersistentDomain(forName: secondName) }
        let second = FolderAccess(scope: scope, defaults: secondStore)
        XCTAssertFalse(second.isLinked)
        let independent = root.appendingPathComponent("Other installation", isDirectory: true)
        try manager.createDirectory(at: independent, withIntermediateDirectories: false)
        try second.remember(independent)

        let access = FolderAccess(scope: scope, defaults: storage)
        XCTAssertTrue(access.isLinked)
        let original = try await access.withFolder { try Data(contentsOf: $0.appendingPathComponent(file)) }
        XCTAssertEqual(original, marker)
        do {
            try await access.openEditor(findEditor: { nil })
            XCTFail("A missing editor should leave the folder linked and report a recovery option")
        } catch FolderAccess.Problem.editorMissing {}

        let moved = root.appendingPathComponent("Moved", isDirectory: true)
        try manager.moveItem(at: folder, to: moved)
        let newName = try await access.withFolder { $0.lastPathComponent }
        XCTAssertEqual(newName, moved.lastPathComponent)
        try manager.removeItem(at: moved)
        do {
            try await access.withFolder { _ in XCTFail("An unavailable directory must not be opened") }
        } catch FolderAccess.Problem.unresolved, FolderAccess.Problem.unavailable {}
        XCTAssertTrue(access.isLinked)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try marker.write(to: folder.appendingPathComponent(file))
        try access.remember(folder)
        let relinked = try await access.withFolder { $0.lastPathComponent }
        XCTAssertEqual(relinked, folder.lastPathComponent)
        access.unlink()
        XCTAssertFalse(initial.isLinked)
        let secondLink = try await second.withFolder { $0.lastPathComponent }
        XCTAssertEqual(secondLink, independent.lastPathComponent)
        second.unlink()
        XCTAssertFalse(second.isLinked)
        XCTAssertTrue(manager.fileExists(atPath: independent.path))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(file)), marker)
    }
}
