import XCTest
@testable import ProjectOS

@MainActor final class SharedDraftTests: XCTestCase {
    func testSharedDraft() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env["PROJECT_OS_DRAFT"], let id = UUID(uuidString: raw) else {
            throw XCTSkip("Run the two-client proof with a local web draft")
        }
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
    }
}
