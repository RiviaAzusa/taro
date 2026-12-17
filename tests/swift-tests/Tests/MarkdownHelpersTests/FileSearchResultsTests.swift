import XCTest
@testable import MarkdownHelpers

final class FileSearchResultsTests: XCTestCase {
    func testOutlinePreservesParentAndHeadingIndexAcrossFiltering() {
        let tree = MarkdownTOC.parse("# API\n## 限制\n# CLI\n## 限制")
        let matches = FileSearchResults.outlineEntries(for: root.appendingPathComponent("Guide.md"), tree: tree)
            .filter { $0.candidate.fileName == "限制" }
        XCTAssertEqual(matches.map { $0.headingIndex }, [1, 3])
        XCTAssertEqual(matches.map { $0.candidate.relativePath }, ["Guide.md/API/限制", "Guide.md/CLI/限制"])
        let empty = FileSearchResults.outlineEntries(for: root, tree: [])
        XCTAssertEqual(empty.count, 1)
        XCTAssertNil(empty.first?.headingIndex)
    }

    private let root = URL(fileURLWithPath: "/project")

    func testBlankQueryPreservesRecencyDeduplicatesAndCapsHistory() throws {
        let urls = (0..<12).map { root.appendingPathComponent("file-\($0).md") }
        let rows = try FileSearchResults.rows(query: "  ", recentURLs: [urls[0]] + urls, snapshot: nil)
        XCTAssertEqual(rows.first, .recentHeading)
        XCTAssertEqual(rows.compactMap { $0.entry?.url }, Array(urls.prefix(10)))
    }

    func testProjectResultsPrecedeOutsideHistoryWithoutDuplicates() throws {
        let recent = [root.appendingPathComponent("guide.md"), URL(fileURLWithPath: "/elsewhere/guide-old.md")]
        let snapshot = ProjectFileIndex.Snapshot(root: root, candidates: [
            .init(relativePath: "guide.md"), .init(relativePath: "guide-new.md"), .init(relativePath: "other.md")
        ], isTruncated: false)
        let rows = try FileSearchResults.rows(query: "guide", recentURLs: recent, snapshot: snapshot)
        XCTAssertEqual(rows.first, .filesHeading)
        XCTAssertEqual(rows[3], .recentHeading)
        XCTAssertEqual(rows.compactMap { $0.entry?.url }, [recent[0], root.appendingPathComponent("guide-new.md"), recent[1]])
        XCTAssertNil(rows.last?.entry?.projectRoot)
        XCTAssertEqual(rows[1].entry?.projectRoot, root)
    }

    func testExactProjectNameBeatsFuzzyLocalAndExternalHistory() throws {
        let snapshot = ProjectFileIndex.Snapshot(root: root, candidates: [
            .init(relativePath: "README-old.md"), .init(relativePath: "api/README.md")
        ], isTruncated: false)
        let recent = [URL(fileURLWithPath: "/else/README.md"), root.appendingPathComponent("README-old.md")]
        let rows = try FileSearchResults.rows(query: "readme.md", recentURLs: recent, snapshot: snapshot)
        XCTAssertEqual(rows.compactMap { $0.entry?.url }, [root.appendingPathComponent("api/README.md"), recent[1], recent[0]])
    }

    func testHistorySearchWithoutProjectAndClearedHistory() throws {
        let recent = URL(fileURLWithPath: "/outside/notes.md")
        XCTAssertEqual(try FileSearchResults.rows(query: "outside/notes", recentURLs: [recent], snapshot: nil).last?.entry?.url, recent)
        XCTAssertEqual(try FileSearchResults.rows(query: "", recentURLs: [], snapshot: nil), [])
        XCTAssertEqual(try FileSearchResults.rows(query: "missing", recentURLs: [recent], snapshot: nil), [])
    }
    func testSymlinkHistoryAndProjectMatchAppearOnlyOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("guide.md")
        let alias = directory.appendingPathComponent("guide-link.md")
        try "# Guide".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        let snapshot = ProjectFileIndex.Snapshot(root: directory, candidates: [
            .init(relativePath: "guide.md")
        ], isTruncated: false)
        let rows = try FileSearchResults.rows(query: "guide", recentURLs: [alias, file], snapshot: snapshot)
        XCTAssertEqual(rows.compactMap { $0.entry?.url }, [file])
        XCTAssertFalse(rows.contains(.recentHeading))
    }

    func testDifferentAliasNameDoesNotHideMatchingRecentTarget() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("guide.md")
        let alias = directory.appendingPathComponent("shortcut.md")
        try "# Guide".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)

        let matching = try FileSearchResults.rows(query: "guide.md", recentURLs: [alias, file], snapshot: nil)
        XCTAssertEqual(matching.compactMap { $0.entry?.url }, [file])
        let aliasMatch = try FileSearchResults.rows(query: "shortcut", recentURLs: [alias, file], snapshot: nil)
        XCTAssertEqual(aliasMatch.compactMap { $0.entry?.url }, [alias])
        let blank = try FileSearchResults.rows(query: "", recentURLs: [alias, file], snapshot: nil)
        XCTAssertEqual(blank.compactMap { $0.entry?.url }, [alias])
    }

    func testCurrentFileIdentityMatchesAnAliasBeforeReloading() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("edited.md")
        let alias = directory.appendingPathComponent("shortcut.md")
        try "Old disk content".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        // The selection guard must recognize this identity without loading old
        // disk content or asking the editor to commit its newer in-memory text.
        XCTAssertEqual(FileSearchResults.resolvedIdentity(file), FileSearchResults.resolvedIdentity(alias))
        XCTAssertNotEqual(FileSearchResults.resolvedIdentity(file),
                          FileSearchResults.resolvedIdentity(directory.appendingPathComponent("other.md")))
    }

}
