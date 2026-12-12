import XCTest
@testable import MarkdownHelpers

final class DocumentHandoffTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/tmp/note.md")

    func testPathRequiresSavedBytesIncludingEditsDuringSave() {
        func prepare(_ body: String, baseline: String) -> DocumentHandoff {
            .prepare(snapshot: .ready(body), fileURL: url, baseline: baseline, embed: false)
        }
        XCTAssertEqual(prepare("draft", baseline: "old"), .save)
        XCTAssertEqual(prepare("draft!", baseline: "draft"), .save)
        XCTAssertEqual(prepare("draft!", baseline: "draft!"), .open(url))
        XCTAssertEqual(prepare("é", baseline: "e\u{301}"), .save)
    }

    func testEmbeddedContentIncludesUnsavedEditsAndDeletions() {
        for body in ["draft", ""] {
            XCTAssertEqual(DocumentHandoff.prepare(snapshot: .ready(body), fileURL: url,
                                                   baseline: "old", embed: true), .embed(url, body))
        }
    }

    func testBothTargetsRequireConfirmedSnapshotAndMaterializedFile() {
        for embed in [true, false] {
            for snapshot in [EditorMarkdownSnapshot.composing, .unavailable] {
                XCTAssertEqual(DocumentHandoff.prepare(snapshot: snapshot, fileURL: url,
                                                       baseline: "old", embed: embed), .stop)
            }
            XCTAssertEqual(DocumentHandoff.prepare(snapshot: .ready(""), fileURL: nil,
                                                   baseline: "", embed: embed), .save)
        }
    }
}
