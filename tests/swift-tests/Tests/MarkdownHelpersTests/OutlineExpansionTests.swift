import Foundation
import XCTest
@testable import MarkdownHelpers

final class OutlineExpansionTests: XCTestCase {
    func testHeadingKeysCountTrimmedTitlesAtEachLevelInDocumentOrder() {
        let item = { (id: Int, level: Int, title: String, children: [TOCItem]) in
            TOCItem(id: id, level: level, title: title, sourceLine: id, children: children)
        }
        let outline = [
            item(1, 1, " Plan ", [
                item(2, 2, "Plan", []),
                item(3, 2, " Plan\t", []),
            ]),
            item(4, 1, "Plan", []),
            item(5, 1, "", []),
        ]
        XCTAssertEqual(OutlineHeadingKey.keys(in: outline), [
            1: "L1:Plan#0",
            2: "L2:Plan#0",
            3: "L2:Plan#1",
            4: "L1:Plan#1",
            5: "L1:#0",
        ])
        XCTAssertEqual(OutlineHeadingKey.keys(in: [item(0, 1, "Prefix", [])] + outline)[3], "L2:Plan#1")
    }

    func testWorkspacePathsStayRelativeToTheirMountedRoot() {
        let root = URL(fileURLWithPath: "/projects/notes", isDirectory: true)
        let rootAlias = URL(fileURLWithPath: "/mount/notes", isDirectory: true)
        XCTAssertNil(WorkspaceFolderPath.relative(root, to: root))
        XCTAssertNil(WorkspaceFolderPath.relative(URL(fileURLWithPath: "/projects/notes-old/folder"), to: root))
        let folder = root.appending(path: "design/第一版", directoryHint: .isDirectory)
        XCTAssertEqual(WorkspaceFolderPath.relative(folder, to: root), "design/第一版")
        XCTAssertEqual(WorkspaceFolderPath.urls(for: ["design/第一版", "../outside", "/absolute", "", "a//b"],
                                                under: rootAlias),
                       [rootAlias.appending(path: "design/第一版", directoryHint: .isDirectory)])
    }

    @MainActor
    func testRefreshAndActiveHeadingExpansionCannotChangeManualState() {
        let expansion = OutlineExpansion()
        var collapsed: Set<String> = []
        func notify(_ key: String, expanded: Bool, filtered: Bool = false) {
            guard expansion.shouldRecord(filtered: filtered) else { return }
            if expanded { collapsed.remove(key) }
            else { collapsed.insert(key) }
        }

        notify("L1:Parent#0", expanded: false)
        expansion.restore {
            // An outline refresh first expands everything and then reapplies
            // saved folds. Highlighting a heading may expand its parent again.
            notify("L1:Parent#0", expanded: true)
            expansion.restore { notify("L1:Parent#0", expanded: true) }
            notify("L1:Other#0", expanded: false)
        }
        notify("L1:Parent#0", expanded: true, filtered: true)
        XCTAssertEqual(collapsed, ["L1:Parent#0"])
        notify("L1:Parent#0", expanded: true)
        XCTAssertTrue(collapsed.isEmpty)
    }
}
