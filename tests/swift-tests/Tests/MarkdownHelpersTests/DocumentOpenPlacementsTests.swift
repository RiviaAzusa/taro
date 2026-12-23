import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class DocumentOpenPlacementsTests: XCTestCase {
    private let firstURL = URL(fileURLWithPath: "/tmp/taro-open/a.md")
    private let secondURL = URL(fileURLWithPath: "/tmp/taro-open/b.md")

    func testReversedWindowCreationKeepsEachRequestsPlacementAndHost() {
        let placements = DocumentOpenPlacements()
        let host = NSWindow()
        let tab = placements.enqueue(url: firstURL, strategy: .newTab, host: host, newlyCreated: true)
        let window = placements.enqueue(url: secondURL, strategy: .newWindow, host: nil)

        let openedWindow = placements.consume(for: secondURL)
        XCTAssertIdentical(openedWindow, window)
        XCTAssertEqual(openedWindow?.strategy, .newWindow)

        let openedTab = placements.consume(for: firstURL.deletingLastPathComponent().appendingPathComponent("./a.md"))
        XCTAssertIdentical(openedTab, tab)
        XCTAssertEqual(openedTab?.strategy, .newTab)
        XCTAssertIdentical(openedTab?.host, host)
        XCTAssertEqual(openedTab?.newlyCreated, true)
        XCTAssertEqual(openedWindow?.newlyCreated, false)
        XCTAssertNil(placements.consume(for: firstURL))
        XCTAssertNil(placements.consume(for: secondURL))
    }

    func testAlreadyOpenFileCompletionLeavesOtherRequestsPending() {
        let placements = DocumentOpenPlacements()
        let existing = placements.enqueue(url: firstURL, strategy: .newTab, host: nil)
        let pending = placements.enqueue(url: secondURL, strategy: .newWindow, host: nil)

        placements.finish(existing)

        XCTAssertNil(placements.consume(for: firstURL))
        XCTAssertIdentical(placements.consume(for: secondURL), pending)
    }

    func testFinishingConsumedRequestDoesNotRemoveNextRequestForSameURL() {
        let placements = DocumentOpenPlacements()
        let first = placements.enqueue(url: firstURL, strategy: .newTab, host: nil)
        let second = placements.enqueue(url: firstURL, strategy: .newWindow, host: nil)

        XCTAssertIdentical(placements.consume(for: firstURL), first)
        placements.finish(first)
        XCTAssertIdentical(placements.consume(for: firstURL), second)
    }

    func testExpiredRequestDoesNotAffectALaterWindowForTheSameFile() {
        let placements = DocumentOpenPlacements()
        let start = ContinuousClock.now
        let stale = placements.enqueue(url: firstURL, strategy: .newTab, host: nil, at: start)
        let later = start + .seconds(301)
        XCTAssertNil(placements.consume(for: firstURL, at: later))

        let fresh = placements.enqueue(url: firstURL, strategy: .newWindow, host: nil, at: later)
        placements.finish(stale)
        XCTAssertIdentical(placements.consume(for: firstURL, at: later), fresh)
    }

    func testPendingPlacementDoesNotRetainClosedHost() {
        let placements = DocumentOpenPlacements()
        let request = autoreleasepool {
            let host = NSWindow()
            host.isReleasedWhenClosed = false
            let request = placements.enqueue(url: firstURL, strategy: .newTab, host: host)
            XCTAssertIdentical(request.host, host)
            host.close()
            return request
        }
        XCTAssertNil(request.host)
    }
}
