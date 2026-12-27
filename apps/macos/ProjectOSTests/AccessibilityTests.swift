import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import ProjectOS

// Read only the hosted fixture or its own sheet. AppKit returns both views
// and proxies for SwiftUI controls. Proxies forward accessibility selectors
// without always declaring the full NSAccessibilityProtocol conformance.
@MainActor final class AccessibilityTests: XCTestCase {
    private let model = Workspace(api: nil)
    private var window: NSWindow?

    @MainActor private struct Item {
        let element: AnyObject
        let role, name: String
        var selectedRows: Int {
            (element as? NSTableView)?.accessibilitySelectedRows()?.count ?? 0
        }

        var value: Any? {
            element.accessibilityValue?()
        }

        func press() -> Bool {
            element.accessibilityPerformPress?() == true
        }
    }

    // Some controls return an attributed title through the Objective-C
    // accessibility API. Inspect the value before Swift bridges it to String.
    private func text(_ element: AnyObject, _ getter: Selector) -> String? {
        guard let object = element as? NSObjectProtocol, object.responds(to: getter),
              let raw = object.perform(getter)?.takeUnretainedValue() else { return nil }
        return (raw as? NSAttributedString)?.string ?? raw as? String
    }

    private func tree() -> [Item] {
        guard let window else { return [] }
        let root = window.attachedSheet ?? window
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var nodes: [Item] = []
        while nodes.count < 1500, let element = pending.popLast() {
            guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
            let role = element.accessibilityRole?()?.rawValue ?? ""
            var name = text(element, #selector(NSAccessibilityProtocol.accessibilityTitle))
            if name?.isEmpty != false {
                name = text(element, #selector(NSAccessibilityProtocol.accessibilityLabel))
            }
            if [kAXTextFieldRole, kAXPopUpButtonRole, kAXTextAreaRole, kAXCheckBoxRole].contains(role),
               name?.isEmpty != false, let label = element.accessibilityTitleUIElement?()
            {
                name = text(label as AnyObject, #selector(NSAccessibilityProtocol.accessibilityValue))
            }
            if role == kAXStaticTextRole {
                name = text(element, #selector(NSAccessibilityProtocol.accessibilityValue)) ?? name
            }
            nodes.append(Item(element: element, role: role, name: name ?? ""))
            // AppKit represents outline rows with virtual objects. Ask the
            // table for existing cells only, without creating offscreen UI.
            if let table = element as? NSTableView {
                let range = table.rows(in: table.visibleRect)
                if range.location != NSNotFound {
                    for row in range.location ..< NSMaxRange(range) {
                        for column in table.tableColumns.indices {
                            if let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) {
                                pending.append(cell)
                            }
                        }
                    }
                }
            }
            let children = element.accessibilityChildren?() ?? []
            pending.append(contentsOf: children.reversed().map { $0 as AnyObject })
        }
        XCTAssertTrue(pending.isEmpty, "Unexpectedly large fixture accessibility tree")
        return nodes
    }

    private func display() throws -> Detail {
        let detail: Detail = try Fixture.read("detail")
        let bytes = try JSONEncoder().encode(detail.project)
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for key in ["release_count", "live_count", "public_count", "ready_count", "planned_count"] {
            row[key] = 0
        }
        let summary = try JSONDecoder().decode(Summary.self, from: JSONSerialization.data(withJSONObject: row))
        model.account = Account(id: detail.project.owner_id, email: "fixture@example.test")
        model.authenticating = false
        model.destination = .projects
        model.page = ProjectPage(items: [summary], total: 1)
        model.options.active = 1
        model.filters.query = "Paper"
        let controller = NSHostingController(rootView: MainWindow().environment(model))
        let window = NSWindow(contentViewController: controller)
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 1260, height: 800))
        window.orderFront(nil)
        // SwiftUI creates its accessibility nodes lazily on the first AX
        // query. The window references returned by the in-process AX client
        // can point back at the application. Discard them and use AppKit.
        var result: CFTypeRef?
        let application = AXUIElementCreateApplication(getpid())
        let status = AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &result)
        XCTAssertEqual(status, .success)
        self.window = window
        return detail
    }

    private func waitFor(_ name: String, role: String, file: StaticString = #filePath, line: UInt = #line)
        async throws -> Item
    {
        let limit = ContinuousClock.now + .seconds(4)
        repeat {
            try await Task.sleep(for: .milliseconds(90))
            if let node = tree().first(where: { $0.role == role && $0.name == name }) {
                return node
            }
        } while ContinuousClock.now < limit
        return try XCTUnwrap(nil as Item?, "Missing \(role) named \(name)", file: file, line: line)
    }

    private func checkLinkPreview(_ url: String, included: Bool, file: StaticString = #filePath,
                                  line: UInt = #line) async throws -> Item
    {
        let limit = ContinuousClock.now + .seconds(4)
        repeat {
            try await Task.sleep(for: .milliseconds(90))
            let fields = tree()
            if let toggle = fields.first(where: { $0.role == kAXCheckBoxRole && $0.name == "Private Links" }),
               let checked = toggle.value as? NSNumber,
               checked.boolValue == included,
               let field = fields.first(where: { $0.role == kAXTextAreaRole && $0.name == "Markdown Preview" }),
               let preview = field.value as? String,
               !preview.isEmpty, preview.contains(url) == included
            {
                return toggle
            }
        } while ContinuousClock.now < limit
        return try XCTUnwrap(nil as Item?, "Handoff privacy setting and accessible preview did not agree",
                             file: file, line: line)
    }

    func testLibraryAndSplitView() async throws {
        let detail = try display()
        defer { window?.close() }
        _ = try await waitFor("Workspace navigation", role: kAXOutlineRole)
        _ = try await waitFor("Search Projects", role: kAXTextFieldRole)
        _ = try await waitFor(detail.project.name, role: kAXStaticTextRole)
        let rows = tree()
        XCTAssertTrue(rows
            .contains { [kAXOutlineRole, kAXTableRole].contains($0.role) && $0.name == "Projects results" })
        XCTAssertEqual(rows.first { $0.name == "Workspace navigation" }?.selectedRows, 1)
        XCTAssertEqual(rows.first { $0.name == "Projects results" }?.selectedRows, 0)
        model.selected = detail.project.id
        model.detail = detail
        _ = try await waitFor("Expand Project", role: kAXButtonRole)
        _ = try await waitFor("Back to List", role: kAXButtonRole)
        let list = try await waitFor("Projects results", role: kAXOutlineRole)
        XCTAssertEqual(list.selectedRows, 1)
        XCTAssertEqual(tree().first { $0.name == "Workspace navigation" }?.selectedRows, 1)
        model.handoff = detail
        _ = try await waitFor("Markdown Preview", role: kAXTextAreaRole)
        for name in ["Notes", "Prompt Text", "Private Links"] {
            let option = try await waitFor(name, role: kAXCheckBoxRole)
            let checked = try XCTUnwrap(option.value as? NSNumber)
            XCTAssertFalse(checked.boolValue)
        }
        let url = try XCTUnwrap(detail.links.first?.url)
        let off = try await checkLinkPreview(url, included: false)
        XCTAssertTrue(off.press())
        let on = try await checkLinkPreview(url, included: true)
        XCTAssertTrue(on.press())
        _ = try await checkLinkPreview(url, included: false)
        let cancel = try await waitFor("Cancel", role: kAXButtonRole)
        XCTAssertTrue(cancel.press())
        let limit = ContinuousClock.now + .seconds(4)
        while tree().contains(where: { $0.name == "Markdown Preview" }), ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(90))
        }
        XCTAssertNil(model.handoff)
        XCTAssertFalse(tree().contains(where: { $0.name == "Markdown Preview" }))
        _ = try await waitFor("Back to List", role: kAXButtonRole)
    }

    func testReleaseControlsAndDateActions() async throws {
        let detail = try display()
        defer { window?.close() }
        _ = try await waitFor("New Project", role: kAXButtonRole)
        model.destination = .queue
        _ = try await waitFor("Search Releases", role: kAXTextFieldRole)
        model.editing = Draft(.releases, in: detail)
        for name in ["Label", "Channel", "Format or Environment", "Version", "Release URL"] {
            _ = try await waitFor(name, role: kAXTextFieldRole)
        }
        for name in ["Release State", "Visibility", "Linked Repository"] {
            _ = try await waitFor(name, role: kAXPopUpButtonRole)
        }
        let add = try await waitFor("Add Planned Date", role: kAXButtonRole)
        XCTAssertTrue(add.press())
        let clear = try await waitFor("Clear Planned Date", role: kAXButtonRole)
        _ = try await waitFor("Add Actual Date", role: kAXButtonRole)
        XCTAssertTrue(clear.press())
        _ = try await waitFor("Add Planned Date", role: kAXButtonRole)
    }
}
