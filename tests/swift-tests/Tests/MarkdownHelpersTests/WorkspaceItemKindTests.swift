import AppKit
import XCTest
@testable import MarkdownHelpers

final class WorkspaceItemKindTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    private func write(_ path: String) throws -> URL {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(path.utf8).write(to: url)
        return url
    }

    func testOpenPanelTypesAreDocumentsAndEverythingElseIsExternal() throws {
        for path in ["note.md", "NOTE.MD", "note.txt"] {
            let url = try write(path)
            XCTAssertEqual(WorkspaceItemKind(url: url, isDirectory: false), .document, path)
        }
        for path in ["image.png", "document.pdf", "Makefile"] {
            let url = try write(path)
            XCTAssertEqual(WorkspaceItemKind(url: url, isDirectory: false), .external, path)
        }
        XCTAssertEqual(WorkspaceItemKind(url: root, isDirectory: true), .directory)
        XCTAssertEqual(WorkspaceItemKind(url: root.appending(path: "draft"), isDirectory: false,
                                         isPlaceholder: true), .document)
    }

    func testChildrenAreLazyAndIncludeVisibleFilesAndPackagesWithFoldersFirst() throws {
        for path in ["index.md", "notes.txt", "pixel.png", "document.pdf", "Makefile", ".hidden.md",
                     "Folder/nested.md", "Empty/.keep", ".hiddenFolder/secret.md",
                     "Demo.app/Contents/secret.md", "Demo.rtfd/TXT.rtf"] {
            _ = try write(path)
        }
        let node = FileNode(url: root, isDirectory: true, settings: .init(mode: .all))

        XCTAssertNil(node.cachedChildren)
        let children = node.children()
        XCTAssertNotNil(node.cachedChildren)
        XCTAssertEqual(Set(children.map(\.displayName)), [
            "Folder", "Empty", "Demo.app", "Demo.rtfd", "index.md", "notes.txt", "pixel.png",
            "document.pdf", "Makefile",
        ])
        XCTAssertEqual(children.prefix(2).map(\.displayName), ["Empty", "Folder"])
        XCTAssertTrue(children.prefix(2).allSatisfy(\.isDirectory))
        XCTAssertFalse(children.dropFirst(2).contains(where: \.isDirectory))
        XCTAssertEqual(children.first { $0.displayName == "notes.txt" }?.kind, .document)
        XCTAssertEqual(children.first { $0.displayName == "Makefile" }?.kind, .external)

        let folder = try XCTUnwrap(children.first { $0.displayName == "Folder" })
        XCTAssertNil(folder.cachedChildren)
        XCTAssertEqual(folder.children().map(\.displayName), ["nested.md"])
        for packageName in ["Demo.app", "Demo.rtfd"] {
            let package = try XCTUnwrap(children.first { $0.displayName == packageName })
            XCTAssertFalse(package.isDirectory)
            XCTAssertEqual(package.kind, .external)
            XCTAssertEqual(package.children(), [])
        }
    }

    func testActivationRoutesDocumentsExternalsAndDirectories() {
        typealias Policy = ProjectNavigatorInteractionPolicy
        XCTAssertEqual(Policy.activationAction(for: .document, trigger: .click(modifiers: [])),
                       .openDocument(newTab: false))
        XCTAssertEqual(Policy.activationAction(for: .document, trigger: .click(modifiers: .command)),
                       .openDocument(newTab: true))
        XCTAssertEqual(Policy.activationAction(for: .document, trigger: .keyboard(quickLook: true)),
                       .openDocument(newTab: false))
        XCTAssertEqual(Policy.activationAction(for: .external, trigger: .click(modifiers: [])), .preview)
        XCTAssertEqual(Policy.activationAction(for: .external, trigger: .click(modifiers: .command)), .select)
        XCTAssertEqual(Policy.activationAction(for: .external, trigger: .doubleClick),
                       .openWithDefaultApplication)
        XCTAssertEqual(Policy.activationAction(for: .external, trigger: .keyboard(quickLook: false)),
                       .openWithDefaultApplication)
        XCTAssertEqual(Policy.activationAction(for: .external, trigger: .keyboard(quickLook: true)), .quickLook)
        XCTAssertEqual(Policy.activationAction(for: .directory, trigger: .click(modifiers: [])), .toggleDirectory)
        XCTAssertEqual(Policy.activationAction(for: .directory, trigger: .doubleClick), .none)
    }

    func testRenameDoesNotInventMarkdownExtensionForExternalFiles() throws {
        let makefile = try write("Makefile")
        let image = try write("image.png")
        let markdown = try write("note.md")

        XCTAssertEqual(ProjectNavigatorRename.normalizedName("README", for: makefile), "README")
        XCTAssertEqual(ProjectNavigatorRename.normalizedName("thumbnail", for: image), "thumbnail")
        XCTAssertEqual(ProjectNavigatorRename.normalizedName("Renamed", for: markdown), "Renamed.md")
        XCTAssertEqual(MarkdownFileNaming.candidateFileNames(base: "Untitled").first, "Untitled.md")
    }
}
