import Foundation
import XCTest
@testable import MarkdownHelpers

final class PendingNewDocumentTests: XCTestCase {
    func testEachPendingDocumentHasItsOwnIdentity() throws {
        let workspace = try makeFolder()
        XCTAssertNotEqual(PendingNewDocument(workspaceRoot: workspace).id,
                          PendingNewDocument(workspaceRoot: workspace).id)
    }

    func testPendingDocumentLeavesTheWorkspaceEmptyAndCanRetryAfterCancellation() throws {
        let workspace = try makeFolder()
        var pending = PendingNewDocument(workspaceRoot: workspace)
        XCTAssertEqual(pending.phase, .awaitingEdit)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: workspace.path).isEmpty)

        XCTAssertTrue(pending.beginMaterialization())
        XCTAssertEqual(pending.phase, .materializing)
        XCTAssertFalse(pending.beginMaterialization())

        pending.materializationFailed()
        XCTAssertEqual(pending.phase, .needsRetry)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: workspace.path).isEmpty)

        XCTAssertTrue(pending.beginMaterialization())
        XCTAssertEqual(pending.phase, .materializing)
    }

    func testWorkspaceResolutionTriesCurrentFavoriteRecentDocumentAndRecentFolderInOrder() throws {
        let current = try makeFolder()
        let favorite = try makeFolder()
        let recentParent = try makeFolder()
        let recentFolder = try makeFolder()
        let recentDocument = recentParent.appending(path: "Recent.md")
        let missing = recentFolder.appending(path: "Missing")
        let staleDocument = missing.appending(path: "Old.md")

        func resolve(current: URL?, favorite: URL?, documents: [URL]) -> URL? {
            PendingNewDocument.workspaceRoot(current: current, favorite: favorite,
                                             recentDocuments: documents, recentFolders: [missing, recentFolder])
        }

        XCTAssertEqual(resolve(current: current, favorite: favorite, documents: [recentDocument]), current)
        XCTAssertEqual(resolve(current: missing, favorite: favorite, documents: [recentDocument]), favorite)
        XCTAssertEqual(resolve(current: nil, favorite: missing, documents: [staleDocument, recentDocument]), recentParent)
        XCTAssertEqual(resolve(current: nil, favorite: nil, documents: [staleDocument]), recentFolder)
    }

    func testNoUsableWorkspaceRequiresASelection() {
        XCTAssertNil(PendingNewDocument.workspaceRoot(current: nil, favorite: nil,
                                                      recentDocuments: [], recentFolders: []))
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.standardizedFileURL
    }
}
