import Foundation
import XCTest
@testable import MarkdownHelpers

final class MarkdownFileNamingTests: XCTestCase {
    func testConflictsKeepTheEarlierFilesAndIncrementTheLocalizedName() throws {
        let folder = try makeFolder()
        let expectedNames = ["未命名.md", "未命名(1).md", "未命名(2).md"]
        for (index, name) in expectedNames.enumerated() {
            let text = "第\(index)份"
            let url = try MarkdownFileNaming.createUniqueFile(in: folder, base: "未命名", contents: Data(text.utf8))
            XCTAssertEqual(url.lastPathComponent, name)
        }
        for (index, name) in expectedNames.enumerated() {
            let bytes = try Data(contentsOf: folder.appending(path: name))
            XCTAssertEqual(bytes, Data("第\(index)份".utf8))
        }
    }

    func testConcurrentCreationsReserveDifferentNames() throws {
        let folder = try makeFolder()
        let first = expectation(description: "First writer")
        let second = expectation(description: "Second writer")
        for (index, finished) in [first, second].enumerated() {
            DispatchQueue.global().async {
                defer { finished.fulfill() }
                do {
                    _ = try MarkdownFileNaming.createUniqueFile(in: folder, base: "Untitled",
                                                                 contents: Data([UInt8(index)]))
                } catch {
                    XCTFail("Create failed: \(error)")
                }
            }
        }
        wait(for: [first, second], timeout: 5)
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(Set(urls.map(\.lastPathComponent)), ["Untitled.md", "Untitled(1).md"])
        XCTAssertEqual(Set(try urls.map { try Data(contentsOf: $0) }), [Data([0]), Data([1])])
    }

    func testExplicitSaveCanCreateAnEmptyFile() throws {
        let folder = try makeFolder()
        let url = try MarkdownFileNaming.createUniqueFile(in: folder, base: "Untitled", contents: Data())
        XCTAssertEqual(try Data(contentsOf: url), Data())
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }
}
