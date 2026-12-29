import Foundation
import XCTest
@testable import MarkdownHelpers

final class ViewStateStoreTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    @MainActor
    func testRoundTripThroughSymlinkAndRename() throws {
        let directory = try makeDirectory()
        let file = directory.appending(path: "original.md")
        let alias = directory.appending(path: "alias.md")
        let moved = directory.appending(path: "moved.md")
        try Data().write(to: file)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        let stateURL = directory.appending(path: "support/view-state.json")
        let store = ViewStateStore(fileURL: stateURL)
        store.updateDocument(for: alias) {
            $0.scrollY = 240
            $0.codeWrapOverrides = ["12345678#0": false]
            $0.collapsedHeadings = ["L1:Heading#0"]
            $0.foldedHeadings = ["L2:B#1", "L1:A#0", "L2:B#1"]
        }
        store.setFolder("one", expanded: true, for: directory)
        store.setFolder("one/two", expanded: true, for: directory)
        store.flushSync()

        let reopened = ViewStateStore(fileURL: stateURL)
        XCTAssertEqual(reopened.document(for: file)?.scrollY, 240)
        XCTAssertEqual(reopened.expandedFolders(for: directory), ["one", "one/two"])

        try FileManager.default.moveItem(at: file, to: moved)
        reopened.migrateDocument(from: file, to: moved)
        reopened.migrateDocument(from: file, to: moved)
        reopened.flushSync()
        let migrated = ViewStateStore(fileURL: stateURL)
        XCTAssertNil(migrated.document(for: file))
        XCTAssertEqual(migrated.document(for: moved)?.scrollY, 240)
        XCTAssertEqual(migrated.document(for: moved)?.codeWrapOverrides, ["12345678#0": false])
        XCTAssertEqual(migrated.document(for: moved)?.foldedHeadings, ["L1:A#0", "L2:B#1"])
        XCTAssertEqual(migrated.document(for: moved)?.collapsedHeadings, ["L1:Heading#0"])
    }

    @MainActor
    func testManualModeSurvivesRenameUntilReset() throws {
        let directory = try makeDirectory()
        let file = directory.appending(path: "Input.md")
        let moved = directory.appending(path: "renamed.md")
        let stateURL = directory.appending(path: "view-state.json")
        let store = ViewStateStore(fileURL: stateURL)
        XCTAssertEqual(store.resolveOpeningMode(for: file, newlyCreated: false) { .readonly }, .readonly)
        XCTAssertNil(store.openingMode(for: file))
        store.setOpeningMode(.wysiwyg, for: file)
        for index in 0...500 {
            store.updateDocument(for: directory.appending(path: "doc-\(index).md")) { $0.scrollY = 100 }
        }
        store.migrateDocument(from: file, to: moved)
        store.flushSync()

        let reopened = ViewStateStore(fileURL: stateURL)
        XCTAssertNil(reopened.openingMode(for: file))
        XCTAssertEqual(reopened.resolveOpeningMode(for: moved, newlyCreated: false) { .source }, .wysiwyg)
        reopened.updateDocument(for: moved) { $0.scrollY = 70 }
        reopened.setOpeningMode(.readonly, for: moved)
        XCTAssertEqual(reopened.openingMode(for: moved), .readonly)
        reopened.setOpeningMode(nil, for: moved)
        reopened.flushSync()
        let reset = ViewStateStore(fileURL: stateURL)
        XCTAssertEqual(reset.resolveOpeningMode(for: moved, newlyCreated: false) { .source }, .source)
        XCTAssertEqual(reset.document(for: moved)?.scrollY, 70)
    }

    @MainActor
    func testNewDocumentIgnoresPreviousFileAtSamePath() throws {
        let directory = try makeDirectory()
        let store = ViewStateStore(fileURL: directory.appending(path: "view-state.json"))
        let file = directory.appending(path: "new.md")
        store.setOpeningMode(.source, for: file)
        XCTAssertEqual(store.resolveOpeningMode(for: file, newlyCreated: true) { .readonly }, .wysiwyg)
        XCTAssertNil(store.openingMode(for: file))
        XCTAssertEqual(store.resolveOpeningMode(for: file, newlyCreated: true) { .source }, .source)
        XCTAssertEqual(store.resolveOpeningMode(for: nil, newlyCreated: false) { .source }, .wysiwyg)
        XCTAssertNil(store.openingMode(for: file))
    }

    @MainActor
    func testSparseDeletion() throws {
        let directory = try makeDirectory()
        let file = directory.appending(path: "notes.md")
        let stateURL = directory.appending(path: "view-state.json")
        let store = ViewStateStore(fileURL: stateURL)
        store.updateDocument(for: file) { $0.scrollY = 20 }
        store.updateDocument(for: file) {
            $0.scrollY = 19
            $0.codeWrapOverrides = [:]
            $0.collapsedHeadings = []
            $0.foldedHeadings = []
        }
        store.setFolder("folder", expanded: true, for: directory)
        store.setFolder("folder", expanded: false, for: directory)
        store.flushSync()
        let reopened = ViewStateStore(fileURL: stateURL)
        XCTAssertNil(reopened.document(for: file))
        XCTAssertTrue(reopened.expandedFolders(for: directory).isEmpty)
    }

    @MainActor
    func testRetainsAllDocumentsAndWorkspaces() throws {
        let directory = try makeDirectory()
        let stateURL = directory.appending(path: "view-state.json")
        let store = ViewStateStore(fileURL: stateURL)
        for index in 0..<500 {
            store.updateDocument(for: directory.appending(path: "doc-\(index).md")) { $0.scrollY = 100 }
        }
        for index in 0..<100 {
            store.setFolder("folder", expanded: true, for: directory.appending(path: "workspace-\(index)"))
        }
        XCTAssertNotNil(store.document(for: directory.appending(path: "doc-0.md")))
        XCTAssertEqual(store.expandedFolders(for: directory.appending(path: "workspace-0")), ["folder"])
        store.updateDocument(for: directory.appending(path: "doc-500.md")) { $0.scrollY = 100 }
        store.setFolder("folder", expanded: true, for: directory.appending(path: "workspace-100"))
        store.flushSync()
        let reopened = ViewStateStore(fileURL: stateURL)
        for index in 0...500 {
            XCTAssertEqual(reopened.document(for: directory.appending(path: "doc-\(index).md"))?.scrollY, 100)
        }
        for index in 0...100 {
            XCTAssertEqual(reopened.expandedFolders(for: directory.appending(path: "workspace-\(index)")), ["folder"])
        }
    }

    @MainActor
    func testRecoversFromMalformedFileAndDebouncesWrites() async throws {
        let directory = try makeDirectory()
        let stateURL = directory.appending(path: "view-state.json")
        let invalid = Data("invalid".utf8)
        try invalid.write(to: stateURL)
        let store = ViewStateStore(fileURL: stateURL)
        let file = directory.appending(path: "notes.md")
        XCTAssertNil(store.document(for: file))
        store.updateDocument(for: file) { $0.scrollY = 30 }
        store.updateDocument(for: file) { $0.scrollY = 60 }
        XCTAssertEqual(try Data(contentsOf: stateURL), invalid)

        let observer = ViewStateStore(fileURL: stateURL)
        XCTAssertNil(observer.document(for: file))
        let deadline = Date().addingTimeInterval(3)
        while observer.document(for: file) == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(observer.document(for: file)?.scrollY, 60)
        XCTAssertEqual(try Data(contentsOf: stateURL), invalid)
    }

    @MainActor
    func testClearingExpandedFoldersRemovesPersistedWorkspace() throws {
        let directory = try makeDirectory()
        let stateURL = directory.appending(path: "view-state.json")
        let store = ViewStateStore(fileURL: stateURL)
        store.setFolder("one", expanded: true, for: directory)
        store.setFolder("two", expanded: true, for: directory)
        store.flushSync()

        store.clearExpandedFolders(for: directory)
        XCTAssertTrue(store.expandedFolders(for: directory).isEmpty)
        store.flushSync()
        XCTAssertTrue(ViewStateStore(fileURL: stateURL).expandedFolders(for: directory).isEmpty)
    }

    @MainActor
    func testReadsDoNotWriteAndNewerVersionIsPreserved() throws {
        let directory = try makeDirectory()
        let stateURL = directory.appending(path: "view-state.json")
        let file = directory.appending(path: "notes.md")
        let store = ViewStateStore(fileURL: stateURL)
        store.updateDocument(for: file) { $0.scrollY = 40 }
        store.setFolder("folder", expanded: true, for: directory)
        store.flushSync()
        let database = directory.appending(path: "state.sqlite")
        let baseline = try Data(contentsOf: database)
        XCTAssertEqual(store.document(for: file)?.scrollY, 40)
        XCTAssertEqual(store.expandedFolders(for: directory), ["folder"])
        store.flushSync()
        XCTAssertEqual(try Data(contentsOf: database), baseline)

        let futureURL = directory.appending(path: "future/view-state.json")
        try FileManager.default.createDirectory(at: futureURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"version":2,"newSchema":true}"#.utf8)
        try newer.write(to: futureURL)
        let reopened = ViewStateStore(fileURL: futureURL)
        reopened.updateDocument(for: file) { $0.scrollY = 80 }
        reopened.flushSync()
        XCTAssertEqual(try Data(contentsOf: futureURL), newer)
    }

    @MainActor
    func testDeletesVerifiedImportAndNeverReimports() throws {
        let directory = try makeDirectory()
        let stateURL = directory.appending(path: "view-state.json")
        let file = directory.appending(path: "笔记.md")
        let position = ReadingPosition(path: "intro", paragraph: 4, fraction: 0.25, progress: 0.6)
        let document = DocumentViewState(scrollY: 350, position: position, codeWrapOverrides: ["block": true],
                                         foldedHeadings: ["intro"], collapsedHeadings: ["summary"])
        let workspace = WorkspaceViewState(lastAccessedAt: 123, expandedFolders: ["notes"])
        let legacy = PersistedViewState(documents: [file.persistedPath: document],
                                        openingModes: [file.persistedPath: EditorMode.source.rawValue],
                                        workspaces: [directory.persistedPath: workspace])
        let data = try JSONEncoder().encode(legacy)
        try data.write(to: stateURL)
        let store = ViewStateStore(fileURL: stateURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
        XCTAssertEqual(store.document(for: file), document)
        XCTAssertEqual(store.openingMode(for: file), .source)
        XCTAssertEqual(store.expandedFolders(for: directory), ["notes"])
        store.updateDocument(for: file) { $0 = DocumentViewState() }
        store.setOpeningMode(nil, for: file)
        store.clearExpandedFolders(for: directory)
        store.flushSync()
        try data.write(to: stateURL)
        let reopened = ViewStateStore(fileURL: stateURL)
        XCTAssertNil(reopened.document(for: file))
        XCTAssertNil(reopened.openingMode(for: file))
        XCTAssertTrue(reopened.expandedFolders(for: directory).isEmpty)
        XCTAssertEqual(try Data(contentsOf: stateURL), data)
    }

    @MainActor
    func testSeparateWritersOnlyChangeTheirOwnRecords() throws {
        let directory = try makeDirectory()
        let stateURL = directory.appending(path: "view-state.json")
        let a = ViewStateStore(fileURL: stateURL)
        let b = ViewStateStore(fileURL: stateURL)
        let file = directory.appending(path: "notes.md")
        a.updateDocument(for: file) { $0.scrollY = 100 }
        b.setOpeningMode(.source, for: file)
        a.flushSync()
        b.flushSync()
        XCTAssertEqual(b.document(for: file)?.scrollY, 100)
        XCTAssertEqual(a.openingMode(for: file), .source)
    }
}
