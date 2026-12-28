import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class FileSearchPanelTests: XCTestCase {
    private let fileName = "智能交互平台_模型路由后端_PRD-R8jFwMmsEiqK3IkkL5Lc_extra_long.md"

    private func chineseStrings() throws -> [String: String] {
        let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let url = root.appending(path: "md-preview/zh-Hans.lproj/Localizable.strings")
        return try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: url))
    }

    func testChineseModeTitles() throws {
        let strings = try chineseStrings()
        for key in ["Rich Text", "WYSIWYG"] { XCTAssertEqual(strings[key], "所见即所得") }
        for key in ["Read Mode", "Read-Only"] { XCTAssertEqual(strings[key], "只读") }
        for key in ["Markdown Source", "Source"] { XCTAssertEqual(strings[key], "源码") }
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }

    func testLongFilenameLeavesRoomForOutlineButton() throws {
        _ = NSApplication.shared
        let row = FileSearchRowView(identifier: .init("FileSearchRow"))
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 470, height: 40))
        row.frame = host.bounds
        host.addSubview(row)
        row.configure(fileName: fileName, relativePath: String(repeating: "模型路由后端/", count: 10) + fileName,
                      projectRoot: nil, nameRanges: [], pathRanges: [], icon: nil)
        row.onOutline = {}
        row.backgroundStyle = .emphasized
        let button = try XCTUnwrap(find(NSButton.self, in: row))
        button.title = try XCTUnwrap(chineseStrings()["Tab for outline"])
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(button.isHidden)
        XCTAssertEqual(button.cell?.usesSingleLineMode, true)
        XCTAssertEqual(button.cell?.wraps, false)
        XCTAssertEqual(button.frame.width, button.intrinsicContentSize.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(button.frame.width, button.attributedTitle.size().width)
        XCTAssertTrue(row.bounds.contains(button.frame))
        let labels = row.subviews.compactMap { $0 as? NSTextField }
        XCTAssertEqual(labels.count, 2)
        for label in labels {
            XCTAssertGreaterThan(label.frame.width, 0)
            XCTAssertLessThanOrEqual(label.frame.maxX + 8, button.frame.minX)
            XCTAssertLessThan(label.frame.width, label.intrinsicContentSize.width)
        }
    }

    func testTabAndButtonOpenSelectedOutlineAndRestoreSearch() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "# Routing\n## Models".write(to: root.appending(path: fileName), atomically: true, encoding: .utf8)
        let controller = FileSearchPanelController(projectRoot: root)
        let panel = FileSearchPanel(contentRect: controller.view.bounds, styleMask: .borderless,
                                    backing: .buffered, defer: false)
        panel.contentViewController = controller
        defer { panel.contentViewController = nil }
        controller.viewDidAppear()
        let field = try XCTUnwrap(panel.queryField)
        let table = try XCTUnwrap(find(NSTableView.self, in: controller.view))
        func waitForRow(_ title: String) async throws -> NSTableCellView {
            let deadline = ContinuousClock.now + .seconds(3)
            while ContinuousClock.now < deadline {
                if table.selectedRow >= 0,
                   let cell = controller.tableView(table, viewFor: nil, row: table.selectedRow) as? NSTableCellView,
                   cell.textField?.stringValue == title { return cell }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw NSError(domain: "Missing row " + title, code: 1)
        }
        func key(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            panel.sendEvent(event)
        }

        field.stringValue = "R8jFw"
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        _ = try await waitForRow(fileName)
        try key(48, "\t")
        _ = try await waitForRow("Routing")
        XCTAssertEqual(field.stringValue, "")
        try key(48, "\u{19}", flags: .shift)
        let row = try await waitForRow(fileName)
        XCTAssertEqual(field.stringValue, "R8jFw")
        row.backgroundStyle = .emphasized
        let button = try XCTUnwrap(find(NSButton.self, in: row))
        XCTAssertFalse(button.isHidden)
        button.performClick(nil)
        _ = try await waitForRow("Routing")
        try key(53, "\u{1b}")
        _ = try await waitForRow(fileName)
        XCTAssertEqual(field.stringValue, "R8jFw")

        try "Plain text".write(to: root.appending(path: fileName), atomically: true, encoding: .utf8)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertTrue(controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertTab(_:))))
        _ = try await waitForRow(NSLocalizedString("Open File", comment: ""))
        XCTAssertTrue(controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertBacktab(_:))))
        _ = try await waitForRow(fileName)
    }
}
