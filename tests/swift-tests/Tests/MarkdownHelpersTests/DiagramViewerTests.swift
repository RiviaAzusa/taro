import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import MarkdownHelpers

final class DiagramViewerTests: XCTestCase {
    @MainActor
    func testViewerFitsBothAxesAndResetsAfterZoom() throws {
        _ = NSApplication.shared
        let viewer = DiagramViewer(image: NSImage(size: CGSize(width: 4000, height: 500)), background: .white)
        viewer.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewer.layoutSubtreeIfNeeded()
        let card = viewer.card
        XCTAssertEqual(card.frame, CGRect(x: 40, y: 32, width: 720, height: 536))
        XCTAssertEqual(card.imageFrame.midX, 360, accuracy: 0.01)
        XCTAssertEqual(card.imageFrame.midY, 268, accuracy: 0.01)
        XCTAssertEqual(card.imageFrame.width, 672, accuracy: 0.01)
        XCTAssertEqual(card.imageFrame.height, 84, accuracy: 0.01)
        let controls = try XCTUnwrap(card.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        let buttons = controls.subviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 3)
        buttons.last?.performClick(nil)
        XCTAssertEqual(card.imageFrame.width, 840, accuracy: 0.01)
        XCTAssertEqual(card.imageFrame.midX, 360, accuracy: 0.01)
        buttons[1].performClick(nil)
        XCTAssertEqual(card.imageFrame.width, 672, accuracy: 0.01)
        var closed = 0
        viewer.onClose = { closed += 1 }
        viewer.cancelOperation(nil)
        XCTAssertEqual(closed, 1)
        for (point, count) in [(CGPoint(x: 400, y: 300), 1), (CGPoint(x: 10, y: 300), 2)] {
            viewer.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: viewer.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            XCTAssertEqual(closed, count)
        }
    }

    @MainActor
    func testRendererKeepsStylesAndTransparentBackground() async throws {
        _ = NSApplication.shared
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="80" height="40" viewBox="0 0 80 40" style="background-color: #fff">\
            <style>svg &gt; .node { fill: #f00 }</style><rect class="node" x="40" width="40" height="40"/></svg>
            """
        let image = try await DiagramRenderer.image(svg: svg, size: CGSize(width: 80, height: 40))
        XCTAssertEqual(image.size, CGSize(width: 80, height: 40))
        XCTAssertTrue(image.representations.first is NSPDFImageRep)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let y = bitmap.pixelsHigh / 2
        XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 4, y: y)).alphaComponent, 0, accuracy: 0.01)
        let node = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 3 / 4, y: y))
        XCTAssertEqual(node.alphaComponent, 1, accuracy: 0.01)
        XCTAssertGreaterThan(node.redComponent, 0.9)
        XCTAssertLessThan(node.blueComponent, 0.2)
    }

    @MainActor
    func testFormatPickerPreservesFilename() {
        _ = NSApplication.shared
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Diagram.v2.png"
        let picker = DiagramFormatPicker(panel: panel)
        panel.accessoryView = picker
        for (index, type) in [(1, UTType.svg), (0, UTType.png)] {
            picker.selectItem(at: index)
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            XCTAssertEqual(panel.allowedContentTypes, [type])
            XCTAssertEqual(panel.nameFieldStringValue, "Diagram.v2." + type.preferredFilenameExtension!)
        }
    }

    @MainActor
    func testDiagramMenuPerformsAction() {
        _ = NSApplication.shared
        let actions = DiagramMenu()
        var clicked = false
        actions.add("Copy as Code", "doc.on.doc") { clicked = true }
        XCTAssertNotNil(actions.menu.items.first?.image)
        actions.menu.performActionForItem(at: 0)
        XCTAssertTrue(clicked)
    }
}
