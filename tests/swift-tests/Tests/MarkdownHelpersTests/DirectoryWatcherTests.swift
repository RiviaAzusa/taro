import AppKit
import XCTest
@testable import MarkdownHelpers

/// A watcher holds one descriptor for its folder. Stopping it — by cancel or
/// by being released with its view — has to close that descriptor.
@MainActor
final class DirectoryWatcherTests: XCTestCase {
    func testCancellingWatchersClosesTheirDescriptors() throws {
        let folder = try makeFolder()
        let before = openDescriptorCount()
        var watchers: [DirectoryWatcher] = []
        for _ in 0..<20 {
            watchers.append(DirectoryWatcher(url: folder) { _ in })
        }
        XCTAssertGreaterThanOrEqual(openDescriptorCount(), before + 15)

        for watcher in watchers { watcher.cancel() }
        drainMainQueue()
        // The count can shift by an unrelated descriptor while waiting; a
        // watcher that kept its folder open would add one per watcher.
        XCTAssertLessThanOrEqual(openDescriptorCount(), before + 2)
    }

    func testReleasingWatchersWithoutCancellingClosesTheirDescriptors() throws {
        let folder = try makeFolder()
        let before = openDescriptorCount()
        do {
            var watchers: [DirectoryWatcher] = []
            for _ in 0..<20 {
                watchers.append(DirectoryWatcher(url: folder) { _ in })
            }
            XCTAssertGreaterThanOrEqual(openDescriptorCount(), before + 15)
        }

        drainMainQueue()
        XCTAssertLessThanOrEqual(openDescriptorCount(), before + 2)
    }

    func testAWatcherReportsTheFolderItWasMadeFor() throws {
        let folder = try makeFolder()
        let reported = expectation(description: "folder change")
        var changedURL: URL?
        let watcher = DirectoryWatcher(url: folder) { url in
            changedURL = url
            reported.fulfill()
        }
        try Data("note".utf8).write(to: folder.appendingPathComponent("note.md"))
        wait(for: [reported], timeout: 5)
        XCTAssertEqual(changedURL?.standardizedFileURL, folder.standardizedFileURL)
        watcher.cancel()
    }

    private func openDescriptorCount() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []).count
    }

    /// The descriptor is closed by the source's cancel handler on the main
    /// queue, which runs while the test waits.
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
