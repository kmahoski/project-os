import AppKit
import SwiftUI
import XCTest
@testable import ProjectOS

/// Render the real split view with only the checked-in fictional records.
/// No system screen capture or access to the desktop Keychain is involved.
@MainActor final class LayoutTests: XCTestCase {
    /// Optional human review. A separate window gets the real, authenticated
    /// app views while the test host remains isolated from the desktop account.
    func testInteractiveWindow() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["PROJECT_OS_WINDOW"] == "1", let email = env["PROJECT_OS_FIXTURE_EMAIL"],
              email.hasPrefix("os-"), email.hasSuffix("@example.test"),
              let password = env["PROJECT_OS_FIXTURE_PASSWORD"]
        else {
            throw XCTSkip("Use pnpm mac:review --interactive")
        }
        let config = try XCTUnwrap(Configuration.current)
        try XCTSkipUnless(["127.0.0.1", "localhost"].contains(config.url.host))
        let service = Service(config, namespace: "test-window-" + UUID().uuidString)
        let model = Workspace(api: service)
        model.authenticating = false
        await model.login(email, password)
        let account = try XCTUnwrap(model.account)
        XCTAssertEqual(account.email, email)
        XCTAssertEqual(model.options.active, 5)
        let controller = NSHostingController(rootView: RootView()
            .environment(model).frame(minWidth: 690, minHeight: 480))
        let window = NSWindow(contentViewController: controller)
        window.title = "Project OS Review"
        window.setContentSize(env["PROJECT_OS_WIDE"] == "1"
            ? .init(width: 1240, height: 820) : .init(width: 740, height: 620))
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let until = ContinuousClock.now + .seconds(300)
        while window.isVisible, ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(250))
        }
        await model.signOut()
        XCTAssertNil(model.account)
        XCTAssertNil(model.detail)
    }

    /// Exercise the actual AppKit field editor in a test-host window. No
    /// synthesized system events, clipboard writes or desktop login needed.
    func testQuickOpenFieldEditor() async throws {
        let model = Workspace(api: nil)
        model.showingJump = true
        let controller = NSHostingController(rootView: QuickOpen().environment(model))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 508, height: 416))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(240))
        let field = try XCTUnwrap(descendant(NSSearchField.self, in: controller.view))
        XCTAssertEqual(field.accessibilityLabel(), "Search or Jump")
        XCTAssertTrue(field.accessibilityHelp()?.contains("Escape") == true)
        XCTAssertEqual(field.maximumRecents, 0)
        XCTAssertNil(field.recentsAutosaveName)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        // With no data the first two destinations are Home and Projects.
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        try await Task.sleep(for: .milliseconds(100))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(model.destination, .projects)
        XCTAssertFalse(model.showingJump)
        model.showingJump = true
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertFalse(model.showingJump)
    }

    func testPreviewReloadCannotUndoIntoExcludedContext() throws {
        var current = "With optional text"
        let binding = Binding(get: { current }, set: { current = $0 })
        let controller = NSHostingController(rootView: PlainEditor(text: binding, label: "Markdown Preview"))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 520, height: 340))
        window.orderFront(nil)
        defer { window.close() }
        controller.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(descendant(NSTextView.self, in: controller.view))
        XCTAssertTrue(window.makeFirstResponder(editor))
        let undo = try XCTUnwrap(editor.undoManager)
        XCTAssertFalse(undo === window.undoManager)
        editor.insertText(" edited", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        editor.breakUndoCoalescing()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(current, "With optional text edited")
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(editor.string, "With optional text")
        XCTAssertEqual(current, "With optional text")
        XCTAssertTrue(undo.canRedo)
        undo.redo()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(editor.string, "With optional text edited")
        XCTAssertEqual(current, "With optional text edited")

        controller.rootView = PlainEditor(text: .constant("Public summary"), label: "Markdown Preview")
        controller.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertTrue(descendant(NSTextView.self, in: controller.view) === editor)
        XCTAssertEqual(editor.string, "Public summary")
        XCTAssertFalse(undo.canUndo, "Replacing a preview must clear its edit history")
        XCTAssertFalse(undo.canRedo)
    }

    func testSidebarSelectionIncludesSavedViews() throws {
        func settle(until condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 2)
            repeat {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            } while !condition() && Date() < deadline
        }
        let model = Workspace(api: nil)
        let detail: Detail = try Fixture.read("detail")
        let view = SavedFilter(id: UUID(), owner_id: detail.project.owner_id, name: "Active Research",
                               filters: FilterSet(["kind": .list(["Research"])]), revision: 1,
                               created_at: detail.project.created_at, updated_at: detail.project.updated_at)
        model.options.saved_filters = [view]
        model.account = Account(id: detail.project.owner_id, email: "studio@example.test")
        model.destination = .home
        let controller = NSHostingController(rootView: MainWindow().environment(model))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 940, height: 720))
        window.orderFront(nil)
        defer { window.close() }
        settle { self.descendant(NSTableView.self, in: controller.view)?.selectedRow ?? -1 >= 0 }
        let sidebar = try XCTUnwrap(descendant(NSTableView.self, in: controller.view))
        XCTAssertGreaterThan(sidebar.numberOfRows, Destination.allCases.count)
        XCTAssertTrue(window.makeFirstResponder(sidebar))
        XCTAssertTrue(sidebar.isAccessibilityElement())
        // SwiftUI supplies the label through its virtual accessibility tree.
        // The backing AppKit outline exposes the role and selected rows directly.
        XCTAssertEqual(sidebar.accessibilityRole(), .outline)
        // Select the saved row and use the native arrow actions across sections.
        let last = try XCTUnwrap((0 ..< sidebar.numberOfRows).last)
        sidebar.selectRowIndexes(IndexSet(integer: last), byExtendingSelection: false)
        settle { model.savedView?.id == view.id }
        XCTAssertEqual(model.savedView?.id, view.id)
        XCTAssertEqual(model.filters, view.filters)
        XCTAssertEqual(sidebar.accessibilitySelectedRows()?.count, 1)
        func arrow(_ key: Int, keyCode: UInt16) throws {
            let characters = String(try XCTUnwrap(UnicodeScalar(key)))
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                       modifierFlags: [.numericPad, .function],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber,
                                                       context: nil, characters: characters,
                                                       charactersIgnoringModifiers: characters,
                                                       isARepeat: false, keyCode: keyCode))
            sidebar.keyDown(with: event)
        }
        try arrow(NSUpArrowFunctionKey, keyCode: 126)
        settle { model.destination == .archive }
        XCTAssertEqual(model.destination, .archive)
        XCTAssertNil(model.savedView)
        try arrow(NSDownArrowFunctionKey, keyCode: 125)
        settle { model.savedView?.id == view.id }
        XCTAssertEqual(model.savedView?.id, view.id)
        XCTAssertEqual(model.destination, .projects)
    }

    private func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let result = view as? T {
            return result
        }
        for child in view.subviews {
            if let result = descendant(type, in: child) {
                return result
            }
        }
        return nil
    }

    func testAdaptiveWorkspace() async throws {
        let detail: Detail = try Fixture.read("detail")
        let bytes = try JSONEncoder().encode(detail.project)
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        row.merge([
            "release_count": 1,
            "live_count": 0,
            "public_count": 0,
            "ready_count": 1,
            "planned_count": 0
        ]) { old, _ in old }
        row["target_date"] = Day.string()
        let summary = try JSONDecoder().decode(Summary.self, from: JSONSerialization.data(withJSONObject: row))
        func demo(_ name: String, _ kind: String, _ next: String, favorite: Bool = false) throws -> Summary {
            var item = row
            item["id"] = UUID().uuidString
            item["name"] = name
            item["kind"] = kind
            item["favorite"] = favorite
            item["next_action"] = next
            let days = ["Book": -2, "Knowledge Base": 4, "Software": 7][kind]
            item["target_date"] = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: .now) }
                .map(Day.string)
            item["priority"] = "Normal"
            item["stack"] = kind == "Software" ? ["Next.js", "SwiftUI", "Supabase"] : []
            item["ready_count"] = 0
            item["release_count"] = 0
            item["last_activity_at"] = Date.now.addingTimeInterval(-7200).ISO8601Format()
            return try JSONDecoder().decode(Summary.self, from: JSONSerialization.data(withJSONObject: item))
        }
        let app = try demo(
            "Margin Notes",
            "Software",
            "Check keyboard navigation in the annotation sidebar.",
            favorite: true
        )
        let book = try demo(
            "The Field Guide to Small Systems",
            "Book",
            "Proofread the chapter on access patterns.",
            favorite: true
        )
        let library = try demo("Archive Index", "Knowledge Base", "Define tags for the first collection.")
        let video = try demo("City Walks", "Video", "Choose the next walking route.")
        let examples = [app, summary, book, library, video]
        let encoded = try JSONEncoder().encode(detail.releases[0])
        let initial = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        func release(_ project: Summary, format: String, days: Int) throws -> QueueItem {
            var release = initial
            release["project_name"] = project.project.name
            if project.id != summary.id {
                release["id"] = UUID().uuidString
                release["project_id"] = project.id.uuidString
                release["channel"] = "Amazon KDP"
                release["label"] = "First Edition"
                release["format"] = format
                release["visibility"] = "Public"
                release["state"] = "Planned"
                release["repository_id"] = nil
                release["planned_date"] = Day.string(.now.addingTimeInterval(Double(days) * 86400))
            }
            return try JSONDecoder().decode(QueueItem.self, from: JSONSerialization.data(withJSONObject: release))
        }
        let model = Workspace(api: nil)
        model.account = Account(id: detail.project.owner_id, email: "studio@example.test")
        model.destination = .projects
        model.page = ProjectPage(items: examples, total: examples.count)
        model.options.active = examples.count
        model.options.favorites = 3
        model.options.saved_filters = [
            SavedFilter(id: UUID(), owner_id: detail.project.owner_id, name: "Active Research",
                        filters: FilterSet(["kind": .list(["Research"])]), revision: 1,
                        created_at: detail.project.created_at, updated_at: detail.project.updated_at)
        ]
        model.queue = try [
            release(book, format: "Paperback", days: 5),
            release(book, format: "Hardcover", days: 12),
            release(summary, format: "Preview", days: 0)
        ]
        model.detail = detail
        model.selected = detail.project.id
        model.authenticating = false
        let wide = NSSize(width: 1240, height: 820)
        let compact = NSSize(width: 720, height: 585)
        try await inspect(MainWindow(), model, size: wide, dark: true, title: "Wide")
        try await inspect(MainWindow(), model, size: compact, dark: false, title: "Narrow")
        model.expandedProject = true
        model.tab = .notes
        try await inspect(MainWindow(), model, size: wide, dark: false, title: "Reading")
        model.historyQuery = "swift π"
        try await inspect(
            ProjectDetail(detail: detail),
            model,
            size: .init(width: 510, height: 520),
            dark: false,
            title: "Note History"
        )
        model.tab = .prompts
        model.historyQuery = "ChatGPT v1"
        try await inspect(ProjectDetail(detail: detail), model, size: .init(width: 362, height: 580),
                          dark: true, title: "Prompt History")
        model.historyQuery = "not found"
        try await inspect(ProjectDetail(detail: detail), model, size: .init(width: 330, height: 560),
                          dark: false, title: "No Matching Prompts")
        model.expandedProject = false
        model.tab = .resume
        row["name"] = "Research Review · " + String(repeating: "UnbrokenLongTitle", count: 14)
        let long = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: row))
        model.detail = Detail(project: long, notes: detail.notes, prompts: detail.prompts,
                              links: detail.links, repositories: detail.repositories, releases: detail.releases)
        try await inspect(MainWindow(), model, size: compact, dark: true, title: "Long Title")
        model.detail = detail
        model.selected = nil
        try await inspect(MainWindow(), model, size: compact, dark: true, title: "List")
        try await inspect(MainWindow(), model, size: wide, dark: false, title: "Table")
        try await inspect(ProjectLibrary(), model, size: .init(width: 316, height: 530),
                          dark: false, title: "Split List")
        model.targets = [book, summary, library]
        model.openTargets()
        let targets = [book, summary, library, app]
        model.page = ProjectPage(items: targets, total: targets.count)
        try await inspect(
            ProjectLibrary(),
            model,
            size: .init(width: 1050, height: 560),
            dark: false,
            title: "Project Targets"
        )
        let saved = try XCTUnwrap(model.options.saved_filters.first)
        model.filters["target"] = ["Overdue", "Today"]
        model.filters.query = "Reading"
        model.updateFilters(saved)
        let update = try XCTUnwrap(model.editing)
        try await inspect(
            Editor(draft: update),
            model,
            size: .init(width: 442, height: 450),
            dark: false,
            title: "Update Filters"
        )
        model.discard(update)
        model.destination = .home
        model.recent = examples
        model.favorites = examples.filter(\.project.favorite)
        try await inspect(MainWindow(), model, size: compact, dark: false, title: "Home")
        try await inspect(MainWindow(), model, size: wide, dark: true, title: "Home Wide")
        try await inspect(
            ProjectLibrary(),
            model,
            size: .init(width: 1090, height: 640),
            dark: true,
            title: "Home Content"
        )
        try await inspect(QuickOpen(), model, size: .init(width: 508, height: 416), dark: false, title: "Jump")
        model.destination = .queue
        model.selectedRelease = detail.releases.first?.id
        model.selected = detail.id
        model.tab = .releases
        try await inspect(MainWindow(), model, size: wide, dark: false, title: "Queue")
        model.queueFilters = QueueFilters(
            query: "1.2",
            channel: "GitHub",
            visibility: "Private",
            state: "Ready", window: .upcoming
        )
        try await inspect(ProjectLibrary(), model, size: .init(width: 316, height: 530),
                          dark: false, title: "Filtered Queue")
        model.destination = .home
        try await inspect(ProjectLibrary(), model, size: .init(width: 316, height: 820),
                          dark: false, title: "Split Home")
        model.selected = nil
        model.selectedRelease = nil
        model.tab = .resume
        try await inspect(Editor(draft: Draft(detail.project, tab: .tools)), model,
                          size: .init(width: 566, height: 695), dark: true, title: "Tools")
        let v2 = PromptInfo(id: UUID(), version: 2, summary: "Add a Swift example", tool: "Claude Code",
                            created_at: detail.project.updated_at)
        let history = Detail(project: detail.project, notes: detail.notes, prompts: [v2] + detail.prompts,
                             links: detail.links, repositories: detail.repositories, releases: detail.releases)
        try await inspect(HandoffSheet(detail: history), model, size: .init(width: 600, height: 540),
                          dark: true, title: "Prompt Selection")
        try await inspect(HandoffSheet(detail: detail), model, size: .init(width: 600, height: 540),
                          dark: false, title: "Handoff")
        let note = MarkdownNote(bodyText: """
        ## Study Protocol
        First line with **emphasis** and [a reference](https://example.org)
        Second line
        - Define a baseline
        - [x] Keep the validation split fixed
        - [ ] Review the results
        > No new samples until the baseline is stable.
        ~~~swift
        let π = 3.14159
        ~~~
        """)
        try await inspect(ScrollView { note.frame(maxWidth: .infinity, alignment: .leading).padding(20) },
                          model, size: .init(width: 435, height: 340),
                          dark: false, title: "Markdown")
        try await inspect(Preferences(), model, size: .init(width: 460, height: 434),
                          dark: true, title: "Settings")
        let clean = Workspace(api: nil)
        let account = try XCTUnwrap(model.account)
        clean.account = account
        try await inspect(RecoverySheet(account: account) {}, clean, size: .init(width: 458, height: 340),
                          dark: false, title: "Recovery file")
        let preview = RecoveryPreview(confirmation: String(repeating: "a", count: 64),
                                      exported_at: "2026-12-10T10:00:00+00:00", projects: 2,
                                      archived: 1, notes: 1, prompt_versions: 2, links: 1,
                                      repositories: 1, releases: 1, saved_filters: 1)
        try await inspect(RecoverySummary(preview: preview).padding(22), clean,
                          size: .init(width: 458, height: 394), dark: true, title: "Recovery review")
        model.account = nil
        try await inspect(Login(), model, size: compact, dark: false, title: "Sign In")
    }
}

@MainActor extension XCTestCase {
    func inspect(_ content: some View, _ model: Workspace, size: NSSize,
                 dark: Bool, title: String, settle: Duration = .milliseconds(260)) async throws
    {
        let scheme = dark ? ColorScheme.dark : ColorScheme.light
        let view = NSHostingView(rootView: content.environment(model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.colorScheme, scheme).preferredColorScheme(scheme))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        window.setContentSize(size)
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: settle)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.bounds.width, size.width, accuracy: 1)
        XCTAssertEqual(view.bounds.height, size.height, accuracy: 1)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: rep)
            // Cached AppKit subviews can leave the material backdrop transparent.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: .init(width: rep.pixelsWide, height: rep.pixelsHigh))
                .fill(using: .destinationOver)
            NSGraphicsContext.restoreGraphicsState()
        }
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        let attachment = XCTAttachment(image: image)
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
