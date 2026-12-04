import AppKit
import XCTest

@testable import MarkdownHelpers

final class EditorDocumentSnapshotTests: XCTestCase {
    @MainActor
    func testShareAndInspectorUseUnsavedSnapshot() throws {
        struct Fixture: Decodable {
            let markdown: String
            let entries: [EditorFrontmatter.Entry]
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../fixtures/rendering/frontmatter_cases.json")
        let data = try Data(contentsOf: url)
        let fixtures = try JSONDecoder().decode([Fixture].self, from: data)
        let bridgeEntries = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        _ = NSApplication.shared
        for (fixture, wire) in zip(fixtures, bridgeEntries) {
            let event = try XCTUnwrap(EditorBridgeEvent.decode([
                "type": "contentChanged",
                "payload": [
                    "docVersion": 42, "dirty": true, "markdown": fixture.markdown,
                    "details": ["contentRevision": 3, "frontmatter": ["entries": try XCTUnwrap(wire["entries"])]],
                ],
            ], as: EditorBridgeEvent.self))
            var content = EditorDocumentContent(diskMarkdown: "Saved body")
            XCTAssertTrue(content.acceptEdit(event.payload))
            XCTAssertFalse(content.acceptEdit(event.payload))
            let snapshot = try XCTUnwrap(content.snapshot)
            XCTAssertEqual(snapshot.details?.contentRevision, 3)
            let metadata = DocumentMetadata.make(url: nil, snapshot: snapshot)
            XCTAssertEqual(metadata.frontmatter?.entries, fixture.entries)
            XCTAssertEqual(metadata.wordCount, 2)
            let share = SharePreviewItem.make(snapshot: snapshot, title: "Draft", fileURL: url)
            XCTAssertEqual(share.item as? String, fixture.markdown)
        }
    }

    func testSavingOlderRevisionKeepsLiveMarkdownForReaders() {
        var content = EditorDocumentContent(diskMarkdown: "Current editor text")
        content.markSaved("An older edit")
        XCTAssertEqual(content.diskMarkdown, "An older edit")
        XCTAssertEqual(content.snapshot?.markdown, "Current editor text")
        content.markSaved("Current editor text")
        XCTAssertNil(content.draftMarkdown)
    }

    @MainActor
    func testResetLeavesFindPasteboardIntact() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var query = DocumentFindQuery()
        query.set("needle", mode: .contains, recordingTo: pasteboard)
        let originalID = query.id
        let changeCount = pasteboard.changeCount
        query.set("", mode: .contains, recordingTo: pasteboard)
        XCTAssertTrue(query.text.isEmpty)
        XCTAssertNotEqual(query.id, originalID)
        XCTAssertEqual(pasteboard.changeCount, changeCount)
        XCTAssertEqual(pasteboard.string(forType: .string), "needle")
    }

    @MainActor
    func testFindUpdateShowsZeroMatchesInFindBar() throws {
        let event = try XCTUnwrap(EditorBridgeEvent.decode([
            "type": "findResultChanged",
            "payload": ["docVersion": 42, "queryId": 9, "activeIndex": -1, "total": 0],
        ], as: EditorBridgeEvent.self))
        XCTAssertFalse(event.applies(to: 41))
        XCTAssertTrue(event.applies(to: 42))
        let update = try XCTUnwrap(event.findUpdate)
        XCTAssertEqual(update.queryID, 9)
        XCTAssertEqual(update.result.total, 0)
        XCTAssertEqual(update.result.index, 0)

        _ = NSApplication.shared
        let bar = FindBar(frame: NSRect(x: 0, y: 0, width: 600, height: FindBar.preferredHeight))
        let labels = bar.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }
        bar.update(matchCount: 1, currentIndex: 1)
        XCTAssertTrue(labels.contains { $0.stringValue == "1 of 1" })
        bar.update(matchCount: update.result.total, currentIndex: update.result.index)
        XCTAssertTrue(labels.contains { $0.stringValue == "Not found" })
    }
}
