import Foundation
import XCTest
@testable import MarkdownHelpers

@MainActor
final class FavoriteFoldersTests: XCTestCase {
    func testLaunchPrefersNewestAccessibleUnfavoritedFolderWithoutReorderingRecents() throws {
        let recent = try makeFolder()
        let older = try makeFolder()
        let favorite = try makeFolder()
        let recents = [recent, older]

        XCTAssertEqual(FavoriteFolders.folderForLaunch(recentFolders: recents, favorites: [favorite]), recent)
        XCTAssertEqual(recents, [recent, older])
    }

    func testLaunchSkipsMissingRecentFolder() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let next = try makeFolder()
        let older = try makeFolder()

        XCTAssertEqual(FavoriteFolders.folderForLaunch(recentFolders: [missing, next, older], favorites: []), next)
    }

    func testLaunchFallsBackToExistingFavoriteResolution() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let outer = try makeFolder()
        let inner = outer.appending(path: "inner", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)

        XCTAssertEqual(FavoriteFolders.folderForLaunch(recentFolders: [missing], favorites: [inner, outer]), outer)
    }

    func testLaunchReturnsNilWithoutAccessibleRecentOrFavoriteFolder() {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

        XCTAssertNil(FavoriteFolders.folderForLaunch(recentFolders: [missing], favorites: [missing]))
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.standardizedFileURL
    }
}
