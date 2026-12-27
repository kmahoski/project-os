import XCTest
@testable import ProjectOS

@MainActor final class SharedDraftTests: XCTestCase {
    // Use the Testing app's own preferences. The second XCTest launch must
    // resolve a real bookmark for the same account, even after signing out.
    private func checkFolder(_ scope: FolderScope, reopening: Bool) async throws {
        let manager = FileManager.default
        let cache = try manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = cache.appendingPathComponent("LocalFolderFixture-" + scope.project.uuidString,
                                                     isDirectory: true)
        let marker = directory.appendingPathComponent("fixture.txt")
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let folder = FolderAccess(scope: scope)
        if !reopening {
            guard !folder.isLinked else { return XCTFail("Expected a new fixture project") }
            try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                try Data(pid.utf8).write(to: marker, options: .withoutOverwriting)
                try folder.remember(directory)
            } catch {
                try? manager.removeItem(at: directory)
                throw error
            }
            XCTAssertTrue(folder.isLinked)
            return
        }

        defer {
            folder.unlink()
            try? manager.removeItem(at: directory)
        }
        let name = "FolderTest-" + UUID().uuidString
        let clean = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { clean.removePersistentDomain(forName: name) }
        XCTAssertFalse(FolderAccess(scope: scope, defaults: clean).isLinked)
        let original = try await folder.withFolder { url in
            try String(contentsOf: url.appendingPathComponent("fixture.txt"), encoding: .utf8)
        }
        XCTAssertNotNil(Int32(original))
        XCTAssertNotEqual(pid, original)
        folder.unlink()
        XCTAssertFalse(folder.isLinked)
        XCTAssertTrue(manager.fileExists(atPath: marker.path))
    }

    func testSharedDraft() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env["PROJECT_OS_DRAFT"], let id = UUID(uuidString: raw) else {
            throw XCTSkip("Run the two-client proof with a local web draft")
        }
        try XCTSkipUnless(Bundle.main.bundleIdentifier?.hasSuffix(".testhost") == true)
        let config = try XCTUnwrap(Configuration.current)
        guard ["127.0.0.1", "localhost"].contains(config.url.host) else { throw XCTSkip("Local only") }
        let service = Service(config, namespace: "test-draft-" + UUID().uuidString)
        let model = Workspace(api: service)
        model.authenticating = false
        let password = try XCTUnwrap(env["PROJECT_OS_FIXTURE_PASSWORD"])
        let email = try XCTUnwrap(env["PROJECT_OS_FIXTURE_EMAIL"])
        try XCTSkipUnless(email.hasSuffix("@example.test"))
        await model.login(email, password)
        XCTAssertNotNil(model.account)
        let value = try await service.detail(id)
        let detail = try XCTUnwrap(value)
        let folder = FolderScope(endpoint: config.url, owner: detail.project.owner_id, project: id)
        if env["PROJECT_OS_REOPEN_FOLDER"] == "1" {
            await model.signOut()
            try await checkFolder(folder, reopening: true)
            return
        }
        XCTAssertEqual(detail.project.status, .draft)
        XCTAssertEqual(detail.project.project_date, env["PROJECT_OS_DAY"])
        let initial: PromptVersion = try Fixture.read("prompt")
        let meta = try XCTUnwrap(detail.prompts.first)
        let first = try await service.prompt(meta.id)
        XCTAssertEqual(first.version, 1)
        XCTAssertTrue(first.body.utf8.elementsEqual(initial.body.utf8))
        let fields: Fields = try Fixture.read("prompt-v2")
        let append = Draft(.prompts, in: detail, changes: fields)
        let appended = await model.save(append.message())
        XCTAssertTrue(appended)
        let history = try await service.detail(id)
        XCTAssertEqual(history?.prompts.map(\.version), [2, 1])
        XCTAssertTrue(model.options.saved_filters
            .contains { $0.name == "Across Devices" && $0.filters.query == "Crosswind" })
        var draft = Draft(detail.project)
        draft.values["next_action"] = .text("Compare the first two readings.")
        draft.values["ai_tools"] = .list(["Claude Code", "Codex CLI"])
        draft.values["ides"] = .list(["Xcode"])
        draft.values["stack"] = .list(["SwiftUI", "Next.js", "C++"])
        let saved = await model.save(draft.message())
        XCTAssertTrue(saved)
        let link = Draft(.links, in: detail, changes: [
            "label": .text("Original Discussion"), "url": .text("https://example.org/origin"),
            "original": .bool(true)
        ])
        let note = Draft(.notes, in: detail, changes: ["body": .text("Recorded on Mac.\n\n**Ready for review.**")])
        let linked = await model.save(link.message())
        let noted = await model.save(note.message())
        XCTAssertTrue(linked && noted)
        let restored = try await service.restore()
        XCTAssertEqual(restored, model.account)
        await model.signOut()
        XCTAssertNil(model.detail)
        XCTAssertNil(model.account)
        XCTAssertTrue(model.page.items.isEmpty)
        let session = try await service.restore()
        XCTAssertNil(session)
        if env["PROJECT_OS_REOPEN_FOLDER"] == "0", testRun?.failureCount == 0 {
            try await checkFolder(folder, reopening: false)
        }
    }
}
