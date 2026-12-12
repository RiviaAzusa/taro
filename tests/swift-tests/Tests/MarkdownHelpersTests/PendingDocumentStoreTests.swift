import Foundation
import Synchronization
import XCTest
@testable import MarkdownHelpers

@MainActor
final class PendingDocumentStoreTests: XCTestCase {
    func testRenameReservesNewNameWithoutWriting() throws {
        let root = try makeFolder()
        let store = PendingDocumentStore()
        let first = store.register(id: UUID(), workspaceRoot: root)
        let other = store.register(id: UUID(), workspaceRoot: root)
        XCTAssertFalse(store.rename(first.id, to: other.name))
        XCTAssertFalse(store.rename(first.id, to: "../outside.md"))
        XCTAssertTrue(store.rename(first.id, to: "计划.md"))
        XCTAssertEqual(store.name(for: first.id), "计划.md")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testTwoDocumentsInOneFolderGetDistinctNames() throws {
        let root = try makeFolder()
        let store = PendingDocumentStore()
        let first = store.register(id: UUID(), workspaceRoot: root, base: "未命名")
        let second = store.register(id: UUID(), workspaceRoot: root, base: "未命名")
        XCTAssertEqual(first.name, "未命名.md")
        XCTAssertEqual(second.name, "未命名(1).md")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testTheNameIsFreeAgainAfterTheDocumentIsGone() throws {
        let root = try makeFolder()
        let store = PendingDocumentStore()
        let first = store.register(id: UUID(), workspaceRoot: root, base: "未命名")
        store.register(id: UUID(), workspaceRoot: root, base: "未命名")
        store.remove(first.id)
        let third = store.register(id: UUID(), workspaceRoot: root, base: "未命名")
        XCTAssertEqual(third.name, first.name)
        XCTAssertNil(store.name(for: first.id))
    }

    func testFoldersDoNotShareNames() throws {
        let store = PendingDocumentStore()
        let first = store.register(id: UUID(), workspaceRoot: try makeFolder(), base: "未命名")
        let second = store.register(id: UUID(), workspaceRoot: try makeFolder(), base: "未命名")
        XCTAssertEqual(first.name, "未命名.md")
        XCTAssertEqual(second.name, first.name)
    }

    func testEveryChangePostsOneNotification() throws {
        let root = try makeFolder()
        let store = PendingDocumentStore()
        let count = Mutex(0)
        let observer = NotificationCenter.default.addObserver(
            forName: PendingDocumentStore.didChangeNotification, object: store, queue: nil
        ) { _ in
            count.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let first = store.register(id: UUID(), workspaceRoot: root, base: "未命名")
        XCTAssertEqual(count.withLock { $0 }, 1)
        XCTAssertEqual(store.register(id: first.id, workspaceRoot: root, base: "未命名"), first)
        XCTAssertEqual(store.placeholders(in: root), [first])
        XCTAssertEqual(count.withLock { $0 }, 1)
        store.remove(first.id)
        XCTAssertEqual(count.withLock { $0 }, 2)
        store.remove(UUID())
        XCTAssertEqual(count.withLock { $0 }, 2)
    }

    func testPlaceholdersListsTheFolderSortedAndStopsAtRemoval() throws {
        let root = try makeFolder()
        let otherRoot = try makeFolder()
        let store = PendingDocumentStore()
        let later = store.register(id: UUID(), workspaceRoot: root, base: "B")
        let earlier = store.register(id: UUID(), workspaceRoot: root, base: "A")
        let other = store.register(id: UUID(), workspaceRoot: otherRoot, base: "A")
        XCTAssertEqual(store.placeholders(in: root), [earlier, later])

        store.remove(later.id)
        store.remove(earlier.id)
        XCTAssertTrue(store.placeholders(in: root).isEmpty)
        XCTAssertEqual(store.placeholders(in: otherRoot), [other])
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.standardizedFileURL
    }
}
