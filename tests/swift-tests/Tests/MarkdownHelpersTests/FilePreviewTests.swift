import AppKit
import QuickLookUI
import XCTest
@testable import MarkdownHelpers

@MainActor
final class FilePreviewTests: XCTestCase {
    func testChangesPreviewItemAndReturnsToSamePane() throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let image = dir.appendingPathComponent("草稿.png")
        let pdf = dir.appendingPathComponent("草稿.pdf")
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        try page.dataWithPDF(inside: page.bounds).write(to: pdf)
        let pixels = try XCTUnwrap(page.bitmapImageRepForCachingDisplay(in: page.bounds))
        try XCTUnwrap(pixels.representation(using: .png, properties: [:])).write(to: image)

        let pane = DocumentPaneHost()
        let window = NSWindow(contentRect: page.bounds, styleMask: .titled, backing: .buffered, defer: false)
        window.contentViewController = pane
        defer { window.contentViewController = nil }
        let editor = NSViewController()
        let text = NSTextView()
        text.string = "Unsaved Markdown"
        text.setSelectedRange(NSRange(location: 3, length: 2))
        editor.view = text
        pane.show(editor)
        let controller = FilePreviewController()
        var opened: URL?
        controller.onOpen = { opened = $0 }
        controller.onReturn = {
            controller.close()
            pane.dismissPreview(controller)
        }
        defer { controller.onReturn = nil }
        pane.showPreview(controller)
        XCTAssertTrue(text.window === window)
        XCTAssertTrue(text.isHidden)
        controller.show(image)
        let preview = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? QLPreviewView }.first)
        XCTAssertEqual(preview.previewItem as? URL, image)
        XCTAssertFalse(preview.autostarts)
        controller.show(pdf)
        XCTAssertEqual(preview.previewItem as? URL, pdf)
        let header = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSStackView }.first)
        let buttons = header.arrangedSubviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 2)
        buttons.last?.performClick(nil)
        XCTAssertEqual(opened, pdf)
        buttons.first?.performClick(nil)
        XCTAssertNil(controller.fileURL)
        XCTAssertTrue(pane.children.first === editor)
        XCTAssertFalse(text.isHidden)
        XCTAssertEqual(text.string, "Unsaved Markdown")
        XCTAssertEqual(text.selectedRange(), NSRange(location: 3, length: 2))
    }
}
