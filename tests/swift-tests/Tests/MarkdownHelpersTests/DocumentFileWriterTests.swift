import Foundation
import XCTest
@testable import MarkdownHelpers

final class DocumentFileWriterTests: XCTestCase {
    private func withDocument(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("document.md"))
    }

    func testExternalChangePreventsReplacementEvenForCanonicallyEquivalentText() throws {
        try withDocument { url in
            let baseline = "café\n"
            let external = "cafe\u{0301}\n"
            try Data(external.utf8).write(to: url)
            let writer = DocumentFileWriter { _, _ in XCTFail("Replaced a changed file") }
            guard case .changed(let observed) = writer.commit("draft", to: url, expecting: .markdown(baseline))
            else { return XCTFail("Expected a conflict") }
            XCTAssertEqual(Data(observed.utf8), Data(external.utf8))
            XCTAssertEqual(try Data(contentsOf: url), Data(external.utf8))
        }
    }

    func testAuthorizedRecreationChecksThatFileIsStillMissing() throws {
        try withDocument { url in
            try Data("restored".utf8).write(to: url)
            let writer = DocumentFileWriter { _, _ in XCTFail("Overwrote a recreated file") }
            guard case .changed("restored") = writer.commit("draft", to: url, expecting: .missing)
            else { return XCTFail("Expected a conflict") }
        }
    }

    func testSuccessfulCommitReplacesMatchingBytes() throws {
        try withDocument { url in
            let baseline = "\u{FEFF}original\r\n"
            let draft = baseline + "new line\r\n"
            try Data(baseline.utf8).write(to: url)
            guard case .saved = DocumentFileWriter().commit(draft, to: url, expecting: .markdown(baseline))
            else { return XCTFail("Expected a successful commit") }
            XCTAssertEqual(try Data(contentsOf: url), Data(draft.utf8))
        }
    }

    func testAtomicReplacementFailurePreservesOriginalBytesAndAllowsRetryWithDraft() throws {
        try assertFailedCommit(
            NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)), kind: .io
        )
    }

    func testPermissionFailurePreservesOriginalAndOffersAuthorization() throws {
        try assertFailedCommit(CocoaError(.fileWriteNoPermission) as NSError, kind: .permission)
    }

    func testDiskFullPreservesOriginalAndOffersSaveAs() throws {
        let error = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
                            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        try assertFailedCommit(error, kind: .outOfSpace)
    }

    private func assertFailedCommit(_ error: NSError, kind: DocumentFileWriter.Failure.Kind) throws {
        try withDocument { url in
            let baseline = "\u{FEFF}original\r\n"
            let draft = "edited\r\n"
            try Data(baseline.utf8).write(to: url)
            var calls = 0
            let failingWriter = DocumentFileWriter { bytes, _ in
                calls += 1
                XCTAssertEqual(bytes, Data(draft.utf8))
                throw error
            }
            guard case .failed(let failure) = failingWriter.commit(draft, to: url, expecting: .markdown(baseline))
            else { return XCTFail("Expected a failed commit") }
            XCTAssertEqual(failure.kind, kind)
            XCTAssertEqual(failure.error, error)
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(try Data(contentsOf: url), Data(baseline.utf8))

            let copy = url.deletingLastPathComponent().appendingPathComponent("copy.md")
            guard case .saved = DocumentFileWriter().commit(draft, to: copy, expecting: .savePanelDestination)
            else { return XCTFail("Expected the draft to remain available to Save As") }
            XCTAssertEqual(try Data(contentsOf: copy), Data(draft.utf8))
        }
    }
}
