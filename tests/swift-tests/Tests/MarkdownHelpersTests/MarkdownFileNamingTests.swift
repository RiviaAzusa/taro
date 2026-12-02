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

    func testAvailableNameSkipsTheFilesOnDisk() throws {
        let folder = try makeFolder()
        for name in ["未命名.md", "未命名(1).md"] {
            try Data().write(to: folder.appending(path: name))
        }
        XCTAssertEqual(MarkdownFileNaming.availableFileName(in: folder, base: "未命名"), "未命名(2).md")
    }

    func testAvailableNameSkipsTheNamesOtherDocumentsShow() throws {
        let folder = try makeFolder()
        let name = MarkdownFileNaming.availableFileName(in: folder, base: "未命名", reserved: ["未命名.md"])
        XCTAssertEqual(name, "未命名(1).md")
    }

    func testCreateUniqueFilePrefersTheReservedName() throws {
        let folder = try makeFolder()
        let url = try MarkdownFileNaming.createUniqueFile(in: folder, base: "未命名",
                                                          contents: Data(), preferring: "未命名(1).md")
        XCTAssertEqual(url.lastPathComponent, "未命名(1).md")
    }

    func testCreateUniqueFileFallsThroughWhenTheReservedNameWasTaken() throws {
        let folder = try makeFolder()
        let taken = folder.appending(path: "未命名(1).md")
        let external = Data("外部内容".utf8)
        try external.write(to: taken)
        try Data().write(to: folder.appending(path: "未命名.md"))
        let body = Data("新文档".utf8)
        let url = try MarkdownFileNaming.createUniqueFile(in: folder, base: "未命名",
                                                          contents: body, preferring: taken.lastPathComponent)
        XCTAssertEqual(url.lastPathComponent, "未命名(2).md")
        XCTAssertEqual(try Data(contentsOf: taken), external)
        XCTAssertEqual(try Data(contentsOf: url), body)
    }

    func testCreateUniqueFileFallsThroughWithoutTakingAnotherReservation() throws {
        let folder = try makeFolder()
        try Data().write(to: folder.appending(path: "未命名.md"))
        let url = try MarkdownFileNaming.createUniqueFile(in: folder, base: "未命名",
                                                          contents: Data(), preferring: "未命名.md",
                                                          excluding: ["未命名(1).md"])
        XCTAssertEqual(url.lastPathComponent, "未命名(2).md")
    }

    func testCandidateNamesPutThePreferredOneFirst() {
        let names = MarkdownFileNaming.candidateFileNames(base: "未命名", preferring: "未命名(2).md")
        XCTAssertEqual(names.first, "未命名(2).md")
        XCTAssertEqual(names.count, 1000)
        XCTAssertEqual(Set(names).count, names.count)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }
}
