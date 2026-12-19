import Foundation
import XCTest
@testable import MarkdownHelpers

final class ProjectFileIndexTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appending(path: "ProjectFileIndexTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
        try super.tearDownWithError()
    }

    /// Creates a file at a path relative to the fixture root, making the
    /// intermediate directories on the way.
    private func write(_ relativePath: String) throws {
        let url = root.appending(path: relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data().write(to: url)
    }

    private func paths(scope: ProjectFileIndex.Scope = .documents,
                       maximumFileCount: Int = ProjectFileIndex.maximumFileCount,
                       maximumDepth: Int = ProjectFileIndex.maximumDepth) -> [String] {
        ProjectFileIndex.build(root: root,
                               scope: scope,
                               maximumFileCount: maximumFileCount,
                               maximumDepth: maximumDepth)
            .candidates.map(\.relativePath).sorted()
    }

    // MARK: - What gets indexed

    func testRegisteredExtensionsAreIndexedCaseInsensitively() throws {
        let names: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtxt", "mdtext", "mdx"]
        XCTAssertEqual(MarkdownFileTypes.extensions, names)
        XCTAssertEqual(MarkdownFileTypes.openPanelExtensions, names.union(["txt"]))
        let files = names.map { "note." + $0.uppercased() }
        for file in files + ["note.txt", "note.pdf"] { try write(file) }
        XCTAssertEqual(paths(), files.sorted())
    }

    func testNavigatorModesAndAttachmentCategories() throws {
        let notes = ["README.MD", "build/report.txt"]
        let attachments = ["photo.HEIC", "diagram.svg", "report.PDF", "audio.mp3", "clip.mov", "plan.docx", "talk.key"]
        let others = ["main.swift", "manifest.json", "archive.zip", "a/node_modules/readme.md", "__pycache__/a.md"]
        for file in notes + attachments + others + [".hidden.md"] { try write(file) }
        XCTAssertEqual(paths(scope: .navigator(.init())), (notes + attachments).sorted())
        XCTAssertEqual(paths(scope: .navigator(.init(mode: .documents))), notes)
        XCTAssertEqual(paths(scope: .navigator(.init(attachments: [.pdf]))), notes + ["report.PDF"])
        XCTAssertEqual(paths(scope: .allFiles), (notes + attachments + others).sorted())
    }

    func testRulesMatchComponentsAndPruneBeforeCountingFiles() throws {
        let hidden = ["a.generated.md", "one/two/b.generated.md", "assets/private/a/b.md", "drafts/x.md"]
        for path in hidden + ["nested/drafts/x.md"] { try write(path) }
        let rules = ["**/*.generated.md", "assets/private/**", "drafts"].map { FileTreeSettings.Rule(pattern: $0) }
        let settings = FileTreeSettings(rules: rules + [.init(pattern: "**/*.md", enabled: false)])
        let snapshot = ProjectFileIndex.build(root: root, scope: .navigator(settings), maximumFileCount: 1)
        XCTAssertFalse(snapshot.isTruncated)
        XCTAssertEqual(snapshot.candidates.map(\.relativePath), ["nested/drafts/x.md"])
        XCTAssertFalse(FileTreeSettings.Rule(pattern: "nested/*.md").matches("nested/drafts/x.md"))
        XCTAssertTrue(FileTreeSettings.Rule(pattern: "nested/**/x.md").matches("nested/x.md"))
        XCTAssertEqual(paths(), (hidden + ["nested/drafts/x.md"]).sorted())
    }

    func testNestedFilesAreFound() throws {
        try write("README.md")
        try write("docs/guide.md")
        try write("docs/deep/nested.md")

        XCTAssertEqual(paths(), ["README.md", "docs/deep/nested.md", "docs/guide.md"])
    }

    func testTheRelativePathIsRelativeToTheRootWithNoLeadingSlash() throws {
        try write("docs/guide.md")

        let candidate = try XCTUnwrap(ProjectFileIndex.build(root: root).candidates.first)
        XCTAssertEqual(candidate.relativePath, "docs/guide.md")
        XCTAssertEqual(candidate.fileName, "guide.md")
    }

    // MARK: - What gets skipped

    func testNonMarkdownFilesAreExcluded() throws {
        try write("README.md")
        try write("notes.txt")
        try write("diagram.png")
        try write("Makefile")

        XCTAssertEqual(paths(), ["README.md"])
    }

    func testAllFilesScopeIncludesTextBinaryExtensionlessFilesAndPackages() throws {
        for file in ["README.md", "notes.txt", "diagram.png", "document.pdf", "Makefile",
                     "Demo.app/Contents/Info.plist", "Demo.rtfd/TXT.rtf"] {
            try write(file)
        }

        XCTAssertEqual(paths(scope: .allFiles), [
            "Demo.app", "Demo.rtfd", "Makefile", "README.md", "diagram.png", "document.pdf", "notes.txt",
        ])
        XCTAssertEqual(paths(), ["README.md"])
        XCTAssertEqual(ProjectFileIndex.build(root: root, scope: .allFiles).scope, .allFiles)
    }

    func testNonMarkdownFilesCannotConsumeTheDocumentScopeFileCap() throws {
        try write("README.md")
        for index in 0..<20 { try write("asset-\(index).png") }

        let snapshot = ProjectFileIndex.build(root: root, maximumFileCount: 1)
        XCTAssertEqual(snapshot.candidates.map(\.relativePath), ["README.md"])
        XCTAssertFalse(snapshot.isTruncated)
    }

    func testHiddenFilesAndDirectoriesAreSkipped() throws {
        try write("README.md")
        try write(".config.md")
        try write(".hidden/secret.md")

        XCTAssertEqual(paths(), ["README.md"])
    }

    func testDependencyAndBuildDirectoriesArePruned() throws {
        try write("README.md")
        try write("node_modules/dep/readme.md")
        try write("Pods/lib/notes.md")
        try write("DerivedData/log.md")
        try write("vendor/thing/doc.md")

        XCTAssertEqual(paths(), ["README.md"])
    }

    func testAPrunedNameOnlyPrunesTheDirectoryNotAFileThatSharesIt() throws {
        // `build` is on the prune list as a directory. A note *called* build.md
        // is a file the reader wrote and must still be findable.
        try write("build.md")
        try write("build/output.md")

        XCTAssertEqual(paths(), ["build.md"])
    }

    // MARK: - Caps

    func testTheWalkStopsAtTheDepthCap() throws {
        try write("a.md")
        try write("one/b.md")
        try write("one/two/c.md")

        XCTAssertEqual(paths(maximumDepth: 2), ["a.md", "one/b.md"])
        XCTAssertEqual(paths(maximumDepth: 3), ["a.md", "one/b.md", "one/two/c.md"])
    }

    func testHittingTheFileCapReportsItself() throws {
        for index in 0..<5 {
            try write("note-\(index).md")
        }

        let capped = ProjectFileIndex.build(root: root, maximumFileCount: 3)
        XCTAssertEqual(capped.candidates.count, 3)
        XCTAssertTrue(capped.isTruncated)
    }

    func testAWalkThatReachesTheEndIsNotTruncated() throws {
        try write("README.md")

        XCTAssertFalse(ProjectFileIndex.build(root: root).isTruncated)
    }

    func testAnEmptyProjectIndexesToNothingRatherThanFailing() {
        let snapshot = ProjectFileIndex.build(root: root)
        XCTAssertTrue(snapshot.candidates.isEmpty)
        XCTAssertFalse(snapshot.isTruncated)
    }

    func testAMissingRootIndexesToNothingRatherThanFailing() {
        let missing = root.appending(path: "does-not-exist")
        XCTAssertTrue(ProjectFileIndex.build(root: missing).candidates.isEmpty)
    }

    // MARK: - Snapshot

    func testASnapshotPutsACandidateBackTogetherIntoAURL() throws {
        try write("docs/guide.md")
        let snapshot = ProjectFileIndex.build(root: root)

        XCTAssertEqual(snapshot.url(at: 0)?.standardizedFileURL,
                       root.appending(path: "docs/guide.md").standardizedFileURL)
        XCTAssertNil(snapshot.url(at: 1))
    }

    // MARK: - Caching

    func testAFreshCacheIsReusedRatherThanRewalked() async throws {
        try write("README.md")
        let clock = TestClock()
        let index = ProjectFileIndex(cacheLifetime: 5, now: clock.now)

        _ = await index.snapshot(for: root)
        try write("added.md")
        clock.advance(by: 4)

        let second = await index.snapshot(for: root)
        XCTAssertEqual(second.candidates.map(\.relativePath), ["README.md"])
    }

    func testAStaleCacheIsRebuilt() async throws {
        try write("README.md")
        let clock = TestClock()
        let index = ProjectFileIndex(cacheLifetime: 5, now: clock.now)

        _ = await index.snapshot(for: root)
        try write("added.md")
        clock.advance(by: 6)

        let second = await index.snapshot(for: root)
        XCTAssertEqual(second.candidates.map(\.relativePath).sorted(), ["README.md", "added.md"])
    }

    func testInvalidatingARootForcesARebuildBeforeTheCacheExpires() async throws {
        try write("README.md")
        let clock = TestClock()
        let index = ProjectFileIndex(cacheLifetime: 5, now: clock.now)

        _ = await index.snapshot(for: root)
        try write("added.md")
        await index.invalidate(root: root)

        let second = await index.snapshot(for: root)
        XCTAssertEqual(second.candidates.map(\.relativePath).sorted(), ["README.md", "added.md"])
    }

    func testScopesHaveIndependentFreshCacheEntries() async throws {
        try write("README.md")
        try write("diagram.png")
        let clock = TestClock()
        let index = ProjectFileIndex(cacheLifetime: 5, now: clock.now)

        let documents = await index.snapshot(for: root, scope: .documents)
        try write("added.md")
        try write("later.txt")
        let allFiles = await index.snapshot(for: root, scope: .allFiles)
        let cachedDocuments = await index.snapshot(for: root, scope: .documents)
        try write("not-yet-visible.png")
        let cachedAllFiles = await index.snapshot(for: root, scope: .allFiles)

        XCTAssertEqual(documents.candidates.map(\.relativePath), ["README.md"])
        XCTAssertEqual(cachedDocuments, documents)
        XCTAssertEqual(allFiles.candidates.map(\.relativePath).sorted(),
                       ["README.md", "added.md", "diagram.png", "later.txt"])
        XCTAssertEqual(cachedAllFiles, allFiles)
    }

    func testDifferentRootsAreCachedSeparately() async throws {
        try write("README.md")
        let other = root.appending(path: "other", directoryHint: .isDirectory)
        try write("other/only-here.md")

        let index = ProjectFileIndex()
        let rootSnapshot = await index.snapshot(for: root)
        let otherSnapshot = await index.snapshot(for: other)

        XCTAssertEqual(rootSnapshot.candidates.map(\.relativePath).sorted(),
                       ["README.md", "other/only-here.md"])
        XCTAssertEqual(otherSnapshot.candidates.map(\.relativePath), ["only-here.md"])
    }

    func testConcurrentRequestsForOneRootShareASingleWalk() async throws {
        try write("README.md")
        let index = ProjectFileIndex()
        // Local copy: `self.root` would drag the test case into the tasks.
        let root = root!

        async let first = index.snapshot(for: root)
        async let second = index.snapshot(for: root)
        let snapshots = await [first, second]

        XCTAssertEqual(snapshots[0], snapshots[1])
    }
}

/// A clock the cache tests can move by hand, so nothing here sleeps.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)

    var now: @Sendable () -> Date {
        { [self] in
            lock.lock()
            defer { lock.unlock() }
            return current
        }
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current += seconds
    }
}
