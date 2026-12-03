import AppKit
import XCTest
@testable import MarkdownHelpers

/// Security-scoped access is started for an operation and released when it
/// ends. Operations that overlap on one folder share a single started
/// resource, so the first one to finish cannot take it from the others.
@MainActor
final class ScopedAccessRegistryTests: XCTestCase {
    func testOverlappingOperationsShareOneStartedAccess() {
        var started: [URL] = []
        var stopped: [URL] = []
        let registry = ScopedAccessRegistry(start: { started.append($0); return true },
                                            stop: { stopped.append($0) })
        let root = standard(URL(fileURLWithPath: "/tmp/project", isDirectory: true))

        XCTAssertTrue(registry.begin(root))
        XCTAssertTrue(registry.begin(root))
        XCTAssertEqual(started, [root])
        XCTAssertEqual(registry.accessCount(for: root), 2)

        // The first operation ends; the second still holds the folder.
        registry.end(root)
        XCTAssertEqual(stopped, [])
        XCTAssertEqual(registry.accessCount(for: root), 1)

        registry.end(root)
        XCTAssertEqual(stopped, [root])
        XCTAssertEqual(registry.accessCount(for: root), 0)
    }

    func testEachRootIsStartedOnceAndReleasedOnItsOwn() {
        var started: [URL] = []
        var stopped: [URL] = []
        let registry = ScopedAccessRegistry(start: { started.append($0); return true },
                                            stop: { stopped.append($0) })
        let first = standard(URL(fileURLWithPath: "/tmp/first", isDirectory: true))
        let second = standard(URL(fileURLWithPath: "/tmp/second", isDirectory: true))

        XCTAssertTrue(registry.begin(first))
        XCTAssertTrue(registry.begin(second))
        XCTAssertEqual(started, [first, second])

        registry.end(first)
        XCTAssertEqual(stopped, [first])
        XCTAssertEqual(registry.accessCount(for: second), 1)

        registry.end(second)
        XCTAssertEqual(stopped, [first, second])
    }

    func testAFailedStartIsNotCounted() {
        var stopped: [URL] = []
        let registry = ScopedAccessRegistry(start: { _ in false }, stop: { stopped.append($0) })
        let root = standard(URL(fileURLWithPath: "/tmp/project", isDirectory: true))

        XCTAssertFalse(registry.begin(root))
        XCTAssertEqual(registry.accessCount(for: root), 0)
        registry.end(root)
        XCTAssertEqual(stopped, [])
    }

    func testReleasesWithoutAMatchingBeginAreIgnored() {
        var stopped: [URL] = []
        let registry = ScopedAccessRegistry(start: { _ in true }, stop: { stopped.append($0) })
        let root = standard(URL(fileURLWithPath: "/tmp/project", isDirectory: true))

        registry.end(root)
        XCTAssertEqual(stopped, [])

        XCTAssertTrue(registry.begin(root))
        registry.end(root)
        registry.end(root)
        XCTAssertEqual(stopped, [root])
    }

    func testPathVariantsOfOneRootShareTheSameAccess() {
        var started: [URL] = []
        let registry = ScopedAccessRegistry(start: { started.append($0); return true }, stop: { _ in })
        let root = standard(URL(fileURLWithPath: "/tmp/project", isDirectory: true))

        XCTAssertTrue(registry.begin(root.appendingPathComponent(".")))
        XCTAssertTrue(registry.begin(root))
        XCTAssertEqual(started, [root])
        XCTAssertEqual(registry.accessCount(for: root), 2)
    }

    private func standard(_ url: URL) -> URL {
        url.standardizedFileURL
    }
}
