import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import MarkdownHelpers

final class PasteboardImageImporterTests: XCTestCase {
    private static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6xkAAAAASUVORK5CYII=")!

    func testPreservesOriginalWebImageFormatsAndExtensions() throws {
        for ext in ["PNG", "jpeg", "gif", "webp", "svg", "avif"] {
            let type = try XCTUnwrap(UTType(filenameExtension: ext))
            let image = try PastedImage(data: Self.png, type: type, originalName: "Photo.\(ext)")
            XCTAssertEqual(image.fileExtension, ext)
            XCTAssertEqual(image.data, Self.png)
        }
    }

    func testConvertsTIFFToPNG() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 1,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.setColor(.red, atX: 0, y: 0)
        bitmap.setColor(.blue, atX: 1, y: 0)
        let tiff = try XCTUnwrap(bitmap.representation(using: .tiff, properties: [:]))
        let image = try PastedImage(data: tiff, type: .tiff, originalName: "Photo.tiff")
        XCTAssertEqual(image.fileExtension, "png")
        XCTAssertEqual(image.data.prefix(8), Self.png.prefix(8))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: image.data))
        XCTAssertEqual(decoded.pixelsWide, 2)
        XCTAssertEqual(decoded.pixelsHigh, 1)
    }

    func testStorageCreatesAssetsAndPreservesExistingFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = root.appendingPathComponent("notes.md")
        let policy = AttachmentStoragePolicy.pastedImages
        let image = try PastedImage(data: Self.png, type: .png, originalName: "Trip ) Plan.png")
        let firstBatch = try policy.save([image, image], for: document)
        let secondBatch = try policy.save([image], for: document)

        XCTAssertEqual((firstBatch + secondBatch).map(\.lastPathComponent),
                       ["Trip ) Plan.png", "Trip ) Plan-1.png", "Trip ) Plan-2.png"])
        for url in firstBatch + secondBatch {
            XCTAssertEqual(url.deletingLastPathComponent().path, root.appendingPathComponent("assets").path)
            XCTAssertEqual(try Data(contentsOf: url), Self.png)
        }
        XCTAssertEqual(MarkdownAssetResolution.markdownPath(for: firstBatch[0], from: document),
                       "assets/Trip%20%29%20Plan.png")
    }

    func testStorageSanitizesNamesAndUsesLocalTimeForPlaceholders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["a/b\\c\u{0001}.png", "image.png", "Paste.png", "Screenshot", nil]
        let images = try names.map { try PastedImage(data: Self.png, type: .png, originalName: $0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 4,
                                                                  hour: 14, minute: 2, second: 3)))
        let files = try AttachmentStoragePolicy.pastedImages.save(images, for: root.appendingPathComponent("notes.md"), date: date)
        XCTAssertEqual(files.map(\.lastPathComponent),
                       ["abc.png", "image-20260104140203.png", "image-20260104140203-1.png",
                        "image-20260104140203-2.png", "image-20260104140203-3.png"])
    }

    @MainActor
    func testReadsFileURLsInPasteboardOrderAndRejectsMixedSelection() throws {
        let files = [URL(fileURLWithPath: "/tmp/B.avif"), URL(fileURLWithPath: "/tmp/A.png")]
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(pasteboard.writeObjects(files as [NSURL]))
        let items = try XCTUnwrap(PasteboardImageImporter.items(from: pasteboard))
        XCTAssertEqual(items.compactMap { item in if case .file(let url) = item { url } else { nil } }, files)

        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects((files + [URL(fileURLWithPath: "/tmp/C.txt")]) as [NSURL]))
        XCTAssertNil(PasteboardImageImporter.items(from: pasteboard))
    }

    @MainActor
    func testClassifiesImageOnlyHTMLAndPrefersOriginalData() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let gif = Data("GIF89a".utf8)
        let html = """
            <!DOCTYPE html><html><head><meta charset="utf-8"></head><body>
            <!--StartFragment--><a href="https://example.org"><img data-src="other.png" src="data:image/gif;base64,\(gif.base64EncodedString())" alt="x > y"></a><!--EndFragment-->
            </body></html>
            """
        let item = NSPasteboardItem()
        item.setString(html, forType: .html)
        item.setData(Self.png, forType: .png)
        XCTAssertTrue(pasteboard.writeObjects([item]))
        let image = try XCTUnwrap(PasteboardImageImporter.items(from: pasteboard)?.first).image()
        XCTAssertEqual(image.fileExtension, "gif")
        XCTAssertEqual(image.data, gif)
    }

    @MainActor
    func testReadsOriginalBrowserAttachmentAlongsideTIFF() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let gif = Data("GIF89a".utf8)
        let file = FileWrapper(regularFileWithContents: gif)
        file.preferredFilename = "Animation.gif"
        let content = NSAttributedString(attachment: NSTextAttachment(fileWrapper: file))
        let rtfd = try XCTUnwrap(content.rtfd(from: NSRange(location: 0, length: content.length), documentAttributes: [:]))
        let item = NSPasteboardItem()
        item.setData(rtfd, forType: .rtfd)
        item.setData(Self.png, forType: .tiff)
        XCTAssertTrue(pasteboard.writeObjects([item]))
        let image = try XCTUnwrap(PasteboardImageImporter.items(from: pasteboard)?.first).image()
        XCTAssertEqual(image.fileExtension, "gif")
        XCTAssertEqual(image.originalName, "Animation.gif")
        XCTAssertEqual(image.data, gif)
    }

    @MainActor
    func testKeepsTextAndRichContentOnDefaultPastePath() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let representations: [(NSPasteboard.PasteboardType, String)] = [
            (.string, "Some text"),
            (.rtf, "{\\rtf1 Rich text}"),
            (.html, "<table><tr><td><img src='cell.png'></td></tr></table>"),
            (.html, "<p>Text<img src='photo.png'></p>"),
            (.html, "<img src='one.png'><img src='two.png'>"),
        ]
        for (type, value) in representations {
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(value, forType: type)
            item.setData(Self.png, forType: .tiff)
            XCTAssertTrue(pasteboard.writeObjects([item]))
            XCTAssertNil(PasteboardImageImporter.items(from: pasteboard), value)
        }
    }
}

extension PasteboardImageImporterTests {
    @MainActor
    func testFileDropAcceptsOneMarkdownReferenceOrAnImageBatch() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let document = URL(fileURLWithPath: "/tmp/notes/复盘.md")
        let guide = URL(fileURLWithPath: "/tmp/docs/API Guide.md")
        XCTAssertTrue(board.writeObjects([guide as NSURL]))
        guard case .link(let file) = EditorWebView.FileDrop(board) else { return XCTFail("Expected Markdown link") }
        XCTAssertEqual(MarkdownAssetResolution.markdownPath(for: file, from: document), "../docs/API%20Guide.md")

        board.clearContents()
        XCTAssertTrue(board.writeObjects([document, guide] as [NSURL]))
        XCTAssertNil(EditorWebView.FileDrop(board))
        let images = ["a.jpg", "b.png"].map { URL(fileURLWithPath: "/tmp/" + $0) }
        board.clearContents()
        XCTAssertTrue(board.writeObjects(images as [NSURL]))
        guard case .images(let items) = EditorWebView.FileDrop(board) else { return XCTFail("Expected images") }
        XCTAssertEqual(items.count, 2)
        board.clearContents()
        XCTAssertTrue(board.writeObjects((images + [guide]) as [NSURL]))
        XCTAssertNil(EditorWebView.FileDrop(board))
    }
}
