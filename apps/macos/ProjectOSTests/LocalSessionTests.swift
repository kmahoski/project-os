import XCTest
@testable import ProjectOS

/// This suite receives a fresh, disposable identity from scripts/test-mac.mjs.
/// Never use a desktop session, even for tests that only read data.
@MainActor final class LocalSessionTests: XCTestCase {
    private func fixture(recovery: Bool = false) throws -> (Configuration, String, String) {
        let env = ProcessInfo.processInfo.environment
        let prefix = recovery ? "PROJECT_OS_RECOVERY_" : "PROJECT_OS_FIXTURE_"
        guard let email = env[prefix + "EMAIL"], let password = env[prefix + "PASSWORD"],
              email.hasPrefix("os-"), email.hasSuffix("@example.test")
        else {
            throw XCTSkip("Run pnpm mac:test with the local Supabase stack running")
        }
        let config = try XCTUnwrap(Configuration.current)
        try XCTSkipUnless(["127.0.0.1", "localhost"].contains(config.url.host))
        return (config, email, password)
    }

    func testWorkspaceRecoveryFromPortableFile() async throws {
        let (config, email, password) = try fixture(recovery: true)
        let api = Service(config, namespace: "test-recovery-" + UUID().uuidString)
        let login = try await api.login(email: email, password: password)
        let url = try XCTUnwrap(Bundle(for: DomainTests.self).url(
            forResource: "recovery", withExtension: "json", subdirectory: "contracts"
        ))
        let document = try RecoveryFile.read(url)
        let preview = try await api.previewWorkspace(document, owner: login.id)
        XCTAssertTrue(preview.valid)
        XCTAssertEqual(preview.projects, 2)
        XCTAssertEqual(preview.archived, 1)
        XCTAssertEqual(preview.prompt_versions, 2)
        let before = try await api.options()
        XCTAssertEqual(before.active, 0)
        XCTAssertTrue(before.saved_filters.isEmpty)
        let request = WorkspaceImport(
            p_document: document,
            p_confirmation: preview.confirmation,
            p_request_id: UUID()
        )
        try await api.importWorkspace(request)
        try await api.importWorkspace(request)
        let after = try await api.options()
        XCTAssertEqual(after.active, 1)
        XCTAssertEqual(after.archived, 1)
        XCTAssertEqual(after.saved_filters.first?.name, "Atlas targets")
        let list = try await api.projects(FilterSet())
        let project = try XCTUnwrap(list.items.first?.project)
        XCTAssertEqual(project.target_date, "2028-02-29")
        XCTAssertEqual(project.owner_id, login.id)
        let loaded = try await api.detail(project.id)
        let detail = try XCTUnwrap(loaded)
        XCTAssertEqual(detail.prompts.count, 2)
        let promptInfo = try XCTUnwrap(detail.prompts.first { $0.version == 1 })
        let prompt = try await api.prompt(promptInfo.id)
        XCTAssertEqual(prompt.body, "  First pass • Прва верзија\n")
        XCTAssertEqual(detail.releases.first?.repository_id, detail.repositories.first?.id)
        do {
            _ = try await api.previewWorkspace(document, owner: login.id)
            XCTFail("A nonempty workspace must decline an import")
        } catch RecoveryError.occupied {}
        try await api.logout()
    }

    func testKeychainRestoration() async throws {
        let (config, email, password) = try fixture()
        let namespace = "test-session-" + UUID().uuidString
        let api = Service(config, namespace: namespace)
        let login = try await api.login(email: email, password: password)
        let second = Service(config, namespace: namespace)
        let restored = try await second.restore()
        XCTAssertEqual(login, restored)
        try await second.logout()
        let after = try await Service(config, namespace: namespace).restore()
        XCTAssertNil(after)
    }

    func testProjectTargetsAndSavedCalendarWindows() async throws {
        let (config, email, password) = try fixture()
        let api = Service(config, namespace: "test-targets-" + UUID().uuidString)
        let model = Workspace(api: api)
        model.account = try await api.login(email: email, password: password)
        let today = Day.string()
        let due = try await api.write(Change(.projects, values: [
            "name": .text("Calendar proof"), "target_date": .text(today)
        ]))
        let previous = try await api.write(Change(.projects, values: [
            "name": .text("Calendar research"), "target_date": .text("2024-02-29")
        ]))
        try await api.write(Change(.projects, values: [
            "name": .text("Calendar shipped"), "target_date": .text(today), "status": .text("Completed")
        ]))
        await model.refresh()
        XCTAssertEqual(model.targets.map(\.id), [previous, due])
        XCTAssertEqual(model.targets.first?.project.targetTiming(on: today), "Overdue")
        XCTAssertEqual(model.targets.last?.project.targetTiming(on: today), "Today")
        model.openTargets()
        await model.openFirstMatch()
        XCTAssertEqual(model.selected, previous)
        let filters = FilterSet(["target": .list(["Today"])])
        let view = try await api.write(Change(.filters, values: [
            "name": .text("Calendar today"), "filters": .object(filters.fields)
        ]))
        let options = try await api.options()
        let saved = try XCTUnwrap(options.saved_filters.first { $0.id == view })
        XCTAssertEqual(saved.filters, filters)
        model.openView(saved)
        await model.openFirstMatch()
        XCTAssertEqual(model.page.items.map(\.id), [due])
        XCTAssertEqual(model.selected, due)
        model.select(nil)
        model.filters["target"] = ["Overdue"]
        model.updateFilters(saved)
        let draft = try XCTUnwrap(model.editing)
        let applied = await model.save(draft.message(), editor: true)
        XCTAssertTrue(applied)
        XCTAssertEqual(model.savedView?.id, view)
        XCTAssertEqual(model.savedView?.revision, 2)
        XCTAssertEqual(model.savedView?.filters["target"], ["Overdue"])
        XCTAssertNil(model.savedView?.filters.fields["_today"])
        XCTAssertEqual(model.page.items.map(\.id), [previous])
        await model.signOut()
        XCTAssertTrue(model.targets.isEmpty)
    }

    func testPublishingFiltersAndBookArchive() async throws {
        let (config, email, password) = try fixture()
        let api = Service(config, namespace: "test-releases-" + UUID().uuidString)
        _ = try await api.login(email: email, password: password)
        let study = try await api.write(Change(.projects, values: [
            "name": .text("Sample Research"), "status": .text("In Progress"), "kind": .text("Research"),
            "favorite": .bool(true), "stack": .list(["Next.js", "C++", ".NET", "next.JS"])
        ]))
        try await api.write(Change(.repositories, parent: study, values: [
            "label": .text("Source"), "url": .text("https://example.org/private"),
            "is_primary": .bool(true), "visibility": .text("Private")
        ]))
        let companion = try await api.write(Change(.repositories, parent: study, values: [
            "label": .text("Demo"), "url": .text("https://example.org/demo"), "visibility": .text("Public")
        ]))
        var query = FilterSet(["query": .text("C++"), "publication": .list(["Public"]),
                               "repository_visibility": .list(["Private"]), "favorite": .bool(true)])
        let before = try await api.projects(query)
        XCTAssertTrue(before.items.isEmpty)
        try await api.write(Change(.releases, parent: study, values: [
            "label": .text("Notebook"), "repository_id": .text(companion.uuidString),
            "visibility": .text("Public"), "state": .text("Live"), "channel": .text("GitHub")
        ]))
        query.toggle("channel", "GitHub")
        query.toggle("state", "Live")
        let published = try await api.projects(query)
        XCTAssertEqual(published.items.map(\.id), [study])
        XCTAssertEqual(published.items.first?.publication, "1 live · 1 public")
        XCTAssertEqual(published.items.first?.project.status, .inProgress)
        XCTAssertEqual(published.items.first?.project.stack, ["Next.js", "C++", ".NET"])
        let releases = try await api.queue()
        XCTAssertEqual(releases.first(where: { $0.release.project_id == study })?.resolvedURL,
                       "https://example.org/demo")
        XCTAssertEqual(
            releases.first(where: { $0.release.project_id == study })?.repositoryLink,
            "Public repository"
        )
        query.query = ".NET Sample C++"
        let crossField = try await api.projects(query)
        XCTAssertEqual(crossField.items.map(\.id), [study])
        query[flag: "words"] = false
        let exact = try await api.projects(query)
        XCTAssertTrue(exact.items.isEmpty)

        let book = try await api.write(Change(.projects, values: [
            "name": .text("Margins"), "kind": .text("Book"), "status": .text("Planned")
        ]))
        for (format, state, day) in [
            ("Kindle", "Live", "2024-02-29"), ("Paperback", "Ready", "2024-03-10"),
            ("Hardcover", "Planned", "2024-11-03")
        ] {
            try await api.write(Change(.releases, parent: book, values: [
                "label": .text("First Edition"), "channel": .text("Amazon KDP"), "format": .text(format),
                "state": .text(state), "planned_date": .text(day)
            ]))
        }
        try await api.write(Change(.projects, id: book, expected: 1, values: ["archived": .bool(true)]))
        let archived = try await api.projects(FilterSet(["archived": .bool(true)]))
        XCTAssertTrue(archived.items.contains { $0.id == book })
        let workspace = Workspace(api: api)
        workspace.account = try await api.restore()
        workspace.navigate(.projects)
        workspace.filters.query = "Sample Research"
        workspace.loadList(reset: true, debounce: true)
        await workspace.openFirstMatch()
        XCTAssertEqual(workspace.selected, study)
        workspace.filters.query = "No results for this example"
        workspace.loadList(reset: true, debounce: true)
        await workspace.openFirstMatch()
        XCTAssertEqual(workspace.selected, study)
        workspace.select(nil)
        let jumps = try await api.quickMatches("Margins")
        XCTAssertEqual(jumps.map(\.id), [book])
        let active = try await api.quickMatches("Next.js")
        XCTAssertTrue(active.contains { $0.id == study })
        let hidden = try await api.queue()
        XCTAssertFalse(hidden.contains { $0.release.project_id == book })
        try await api.write(Change(.projects, id: book, expected: 2, values: ["archived": .bool(false)]))
        let restored = try await api.detail(book)
        let detail = try XCTUnwrap(restored)
        XCTAssertNil(detail.project.archived_at)
        XCTAssertTrue(detail.project.stack.isEmpty && detail.project.ides.isEmpty && detail.repositories.isEmpty)
        XCTAssertEqual(detail.project.status, .planned)
        XCTAssertEqual(detail.releases.map(\.format), ["Kindle", "Paperback", "Hardcover"])
        XCTAssertEqual(detail.releases.map(\.planned_date), ["2024-02-29", "2024-03-10", "2024-11-03"])
        XCTAssertEqual(detail.upcoming?.state, .ready)
        try await api.logout()
    }

    func testContinueEditingAfterUnconfirmedCreate() async throws {
        let (config, email, password) = try fixture()
        let api = Service(config, namespace: "test-continue-" + UUID().uuidString)
        _ = try await api.login(email: email, password: password)

        var draft = Draft(.projects, changes: ["name": .text("Provisional")])
        let inserted = draft.message()
        try await api.write(inserted)
        draft.pending = inserted
        XCTAssertFalse(draft.resumedEditing)
        draft.values["name"] = .text("Revised")
        XCTAssertTrue(draft.resumedEditing)
        let id = try XCTUnwrap(draft.projectID)
        let initial = try await api.detail(id)
        let server = try XCTUnwrap(draft.current(in: initial, options: WorkspaceOptions()))
        draft.rebase(on: server.fields, revision: server.revision, keepChanges: true)
        XCTAssertEqual(draft.id, inserted.id)
        XCTAssertNil(draft.pending)
        XCTAssertFalse(draft.capture)
        XCTAssertEqual(draft.message().values, ["name": .text("Revised")])
        let update = draft.message()
        let before = try await api.writeConfirmed(update)
        XCTAssertFalse(before)
        try await api.write(update)
        let after = try await api.writeConfirmed(update)
        XCTAssertTrue(after)

        var prompt = Draft(.prompts, in: initial, changes: ["body": .text("Version one")])
        let first = prompt.message()
        try await api.write(first)
        prompt.pending = first
        prompt.values["body"] = .text("Intentional follow-up")
        let updated = try await api.detail(id)
        let latest = try XCTUnwrap(updated?.prompts.first)
        XCTAssertEqual(latest.id, prompt.id)
        prompt.rebase(on: first.values, revision: latest.version, keepChanges: true, promptAlreadySaved: true)
        XCTAssertNotEqual(prompt.id, first.id)
        XCTAssertEqual(prompt.message().expected, 1)
        try await api.write(prompt.message())
        try await api.write(prompt.message())

        let final = try await api.detail(id)
        XCTAssertEqual(final?.project.name, "Revised")
        XCTAssertEqual(final?.project.revision, 2)
        XCTAssertEqual(final?.prompts.map(\.id), [prompt.id, first.id])
        let original = try await api.prompt(first.id)
        let followUp = try await api.prompt(prompt.id)
        XCTAssertEqual(original.body, "Version one")
        XCTAssertEqual(followUp.body, "Intentional follow-up")
        try await api.logout()
    }

    func testRecoverRemovedNoteIntoIndependentDraft() async throws {
        let (config, email, password) = try fixture()
        let api = Service(config, namespace: "test-recovery-" + UUID().uuidString)
        _ = try await api.login(email: email, password: password)
        let id = try await api.write(Change(.projects, values: ["name": .text("Draft Recovery")]))
        let noteID = try await api.write(Change(.notes, parent: id, values: [
            "body": .text("First draft"), "note_date": .text("2024-02-29")
        ]))
        let initial = try await api.detail(id)
        let note = try XCTUnwrap(initial?.notes.first)
        var draft = Draft(note)
        draft.values["body"] = .text("My unsaved text")
        try await api.write(Change(
            .notes,
            id: noteID,
            parent: id,
            expected: note.revision,
            values: [:],
            remove: true
        ))
        do {
            try await api.write(draft.message())
            XCTFail("Edits must not silently recreate a deleted record")
        } catch {
            XCTAssertTrue(api.isConflict(error))
        }
        let latest = try await api.detail(id)
        let copy = try XCTUnwrap(draft.recovered(in: latest, options: WorkspaceOptions()))
        XCTAssertNotEqual(copy.id, noteID)
        XCTAssertNotEqual(copy.request, draft.request)
        XCTAssertEqual(copy.expected, 0)
        XCTAssertTrue(copy.unsaved)
        try await api.write(copy.message())
        try await api.write(copy.message())
        let restored = try await api.detail(id)
        XCTAssertEqual(restored?.notes.count, 1)
        XCTAssertEqual(restored?.notes.first?.id, copy.id)
        XCTAssertEqual(restored?.notes.first?.body, "My unsaved text")
        XCTAssertEqual(restored?.notes.first?.note_date, "2024-02-29")
        try await api.logout()
    }

    func testConcurrentDraftAndPromptHistory() async throws {
        let (config, email, password) = try fixture()
        let api = Service(config, namespace: "test-editor-" + UUID().uuidString)
        let second = Service(config, namespace: "test-peer-" + UUID().uuidString)
        let model = Workspace(api: api)
        model.authenticating = false
        await model.login(email, password)
        _ = try await second.login(email: email, password: password)
        let create = Draft(
            .projects,
            changes: ["name": .text("  Field Notes  "), "project_date": .text("2024-02-29")]
        )
        let saved = await model.save(create.message())
        XCTAssertTrue(saved)
        let detail = try XCTUnwrap(model.detail)
        XCTAssertEqual(detail.project.name, "Field Notes")
        model.handoff = detail
        XCTAssertEqual(detail.project.project_date, "2024-02-29")
        XCTAssertEqual(detail.project.status, .draft)
        var local = Draft(detail.project)
        local.values["next_action"] = .text("Keep this")
        model.keep(local)
        try await second.write(Change(.projects, id: create.id, expected: local.expected, values: [
            "name": .text("Remote Title"), "next_action": .text("Another suggestion")
        ]))
        let accepted = await model.save(local.message(), editor: true)
        XCTAssertFalse(accepted)
        XCTAssertNil(model.retry)
        XCTAssertEqual(model.drafts.first?.values["next_action"], .text("Keep this"))
        let server = try XCTUnwrap(local.current(in: model.detail, options: model.options))
        XCTAssertEqual(server.fields["next_action"], .text("Another suggestion"))
        XCTAssertEqual(model.handoff?.project.name, "Field Notes")
        XCTAssertNil(model.handoff?.project.next_action)
        model.handoff = nil
        try await inspect(Editor(draft: local), model, size: .init(width: 566, height: 695),
                          dark: false, title: "Merge Review", settle: .seconds(1))
        local.rebase(on: server.fields, revision: server.revision, keepChanges: true)
        let merged = await model.save(local.message(), editor: true)
        XCTAssertTrue(merged)
        XCTAssertTrue(model.drafts.isEmpty)
        XCTAssertEqual(model.detail?.project.name, "Remote Title")
        XCTAssertEqual(model.detail?.project.next_action, "Keep this")

        let body = String(repeating: "  Καλημέρα — 進捗 \n```swift\nlet π = 3.14\n```\n", count: 3200)
        let append = Draft(.prompts, in: detail, changes: ["body": .text(body)])
        try await api.write(append.message())
        try await api.write(append.message())
        let competing = Draft(.prompts, in: detail, changes: ["body": .text("Second writer")])
        do {
            try await second.write(competing.message())
            XCTFail("Concurrent append should require review")
        } catch {
            XCTAssertTrue(second.isConflict(error))
        }
        await model.refresh(manual: true)
        XCTAssertEqual(model.detail?.prompts.map(\.version), [1])
        let stored = try await api.prompt(append.id)
        XCTAssertTrue(stored.body.utf8.elementsEqual(body.utf8))
        XCTAssertNil(model.promptPreview)
        let prompt = try XCTUnwrap(model.detail?.prompts.first)
        let late = try XCTUnwrap(model.loadPrompt(prompt, copyOnly: false))
        XCTAssertEqual(model.pendingPrompt?.info.id, prompt.id)
        model.edit(Draft(detail.project))
        await late.value
        XCTAssertTrue(late.isCancelled)
        XCTAssertNil(model.pendingPrompt)
        XCTAssertNil(model.promptPreview)
        model.editing = nil
        model.tab = .prompts
        let filtered = try XCTUnwrap(model.loadPrompt(prompt, copyOnly: false))
        model.historyQuery = "other"
        await filtered.value
        XCTAssertTrue(filtered.isCancelled)
        XCTAssertNil(model.pendingPrompt)
        XCTAssertNil(model.promptPreview)
        model.historyQuery = ""
        let available = try XCTUnwrap(model.loadPrompt(prompt, copyOnly: false))
        await available.value
        XCTAssertTrue(model.promptPreview?.value.body.utf8.elementsEqual(body.utf8) == true)
        await model.signOut()
        XCTAssertNil(model.promptPreview)
        XCTAssertNil(model.handoff)
        XCTAssertNil(model.account)
        XCTAssertNil(model.detail)
        XCTAssertTrue(model.page.items.isEmpty)
        XCTAssertTrue(model.drafts.isEmpty)
        let peerAccount = try await second.restore()
        XCTAssertEqual(peerAccount?.email, email)
        try await second.logout()
    }
}
