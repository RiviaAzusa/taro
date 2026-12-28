import UniformTypeIdentifiers
import XCTest
@testable import MarkdownHelpers

final class MarkdownAssetResolutionTests: XCTestCase {

    func testSelectedWebAddressPreservesExplicitSchemeAndPath() {
        for text in ["https://ola.cv", "http://localhost:3000/a?q=1#b", "tarotaro.cv", "example.org/path"] {
            let expected = text.hasPrefix("http") ? text : "https://" + text
            XCTAssertEqual(MarkdownLinkTarget.webAddress(forSelection: text), expected)
        }
    }

    func testLinkEditorFallbackForEmptyOrNonWebSelection() {
        for text in ["", "域名站", "访问 ola.cv", "ola.cv\n", "note.md", "./note.md", "a@ola.cv", "file:///tmp/a"] {
            XCTAssertNil(MarkdownLinkTarget.webAddress(forSelection: text), text)
        }
    }

    // MARK: baseHref(forFolder:)

    func testBaseHrefMirrorsFolderPathWithTrailingSlash() {
        let folder = URL(fileURLWithPath: "/Users/me/notes/sub", isDirectory: true)
        XCTAssertEqual(
            MarkdownAssetResolution.baseHref(forFolder: folder),
            "md-asset:///Users/me/notes/sub/"
        )
    }

    func testBaseHrefPercentEncodesSpecialCharacters() {
        let folder = URL(fileURLWithPath: "/Users/me/My Notes", isDirectory: true)
        XCTAssertEqual(
            MarkdownAssetResolution.baseHref(forFolder: folder),
            "md-asset:///Users/me/My%20Notes/"
        )
    }

    // MARK: fileURL(for:)

    func testFileURLMapsAssetPathToAbsoluteFilePath() {
        let asset = URL(string: "md-asset:///Users/me/notes/img.png")!
        XCTAssertEqual(
            MarkdownAssetResolution.fileURL(for: asset)?.path,
            "/Users/me/notes/img.png"
        )
    }

    func testFileURLDecodesPercentEncoding() {
        let asset = URL(string: "md-asset:///Users/me/My%20Notes/a%20b.md")!
        XCTAssertEqual(
            MarkdownAssetResolution.fileURL(for: asset)?.path,
            "/Users/me/My Notes/a b.md"
        )
    }

    func testFileURLStandardizesTraversalSegments() {
        let asset = URL(string: "md-asset:///Users/me/notes/sub/../sibling.md")!
        XCTAssertEqual(
            MarkdownAssetResolution.fileURL(for: asset)?.path,
            "/Users/me/notes/sibling.md"
        )
    }

    func testFileURLRejectsRootAndEmptyPaths() {
        XCTAssertNil(MarkdownAssetResolution.fileURL(for: URL(string: "md-asset:///")!))
        XCTAssertNil(MarkdownAssetResolution.fileURL(for: URL(string: "md-asset://")!))
    }

    func testFileURLRejectsNonEmptyHost() {
        XCTAssertNil(MarkdownAssetResolution.fileURL(for: URL(string: "md-asset://example.com/etc/hosts")!))
        XCTAssertNil(MarkdownAssetResolution.fileURL(for: URL(string: "md-asset://__vendor/katex.min.js")!))
    }

    func testFileURLRejectsOtherSchemes() {
        XCTAssertNil(MarkdownAssetResolution.fileURL(for: URL(string: "file:///etc/hosts")!))
        XCTAssertNil(MarkdownAssetResolution.fileURL(for: URL(string: "https://example.com/a.md")!))
    }

    // MARK: End-to-end relative resolution

    /// Mirrors what WebKit does with a relative href against the page
    /// `<base>`: a `../` link climbs into the parent folder and maps back to
    /// the right file — the behaviour the base-href design exists to enable.
    func testParentRelativeLinkResolvesAgainstBaseHref() {
        let folder = URL(fileURLWithPath: "/Users/me/notes/sub", isDirectory: true)
        let base = URL(string: MarkdownAssetResolution.baseHref(forFolder: folder))!
        let clicked = URL(string: "../sibling.md", relativeTo: base)!.absoluteURL
        XCTAssertEqual(
            MarkdownAssetResolution.fileURL(for: clicked)?.path,
            "/Users/me/notes/sibling.md"
        )
    }

    func testSameFolderRelativeLinkResolvesAgainstBaseHref() {
        let folder = URL(fileURLWithPath: "/Users/me/notes/sub", isDirectory: true)
        let base = URL(string: MarkdownAssetResolution.baseHref(forFolder: folder))!
        let clicked = URL(string: "images/pic.png", relativeTo: base)!.absoluteURL
        XCTAssertEqual(
            MarkdownAssetResolution.fileURL(for: clicked)?.path,
            "/Users/me/notes/sub/images/pic.png"
        )
    }

    // MARK: - What the page may load

    /// A 1×1 PNG.
    private let pngBytes = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!
    private let keyBytes = Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)

    /// Writes `files` into a fresh folder and returns a page request for
    /// each, resolved against the folder's base href as WebKit would.
    private func requests(for files: [String: Data]) throws -> (folder: URL, urls: [String: URL]) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let base = URL(string: MarkdownAssetResolution.baseHref(forFolder: folder))!
        var urls: [String: URL] = [:]
        for (name, data) in files {
            try data.write(to: folder.appendingPathComponent(name))
            urls[name] = URL(string: name, relativeTo: base)!.absoluteURL
        }
        return (folder, urls)
    }

    func testMediaFilesAreServed() throws {
        let names = ["pic.png", "photo.HEIC", "diagram.svg", "demo.mp4", "clip.m4a", "doc.pdf"]
        let (_, urls) = try requests(for: Dictionary(uniqueKeysWithValues: names.map { ($0, Data("x".utf8)) }))
        for name in names {
            XCTAssertNotNil(MarkdownAssetResolution.servableFile(for: urls[name]!), name)
        }
        XCTAssertEqual(MarkdownAssetResolution.servableFile(for: urls["pic.png"]!)?.type, .png)
    }

    func testOtherFilesAreRefused() throws {
        let names = ["id_ed25519", ".env", "other.md", "data.json", "page.html"]
        let (_, urls) = try requests(for: Dictionary(uniqueKeysWithValues: names.map { ($0, keyBytes) }))
        for name in names {
            XCTAssertNil(MarkdownAssetResolution.servableFile(for: urls[name]!), name)
        }
    }

    func testImageWithoutAnImageExtensionIsServedAsAnImage() throws {
        let (_, urls) = try requests(for: ["logo": pngBytes])
        XCTAssertEqual(MarkdownAssetResolution.servableFile(for: urls["logo"]!)?.type, .png)
    }

    func testFoldersAndMissingFilesAreRefused() throws {
        let (folder, _) = try requests(for: [:])
        let base = URL(string: MarkdownAssetResolution.baseHref(forFolder: folder))!
        XCTAssertNil(MarkdownAssetResolution.servableFile(for: base))
        XCTAssertNil(MarkdownAssetResolution.servableFile(for: URL(string: "missing.png", relativeTo: base)!.absoluteURL))
    }

    /// A link named like an image must be judged by the file it points at,
    /// or a cloned repository could ship `pic.png -> ~/.ssh/id_ed25519`.
    func testSymbolicLinkIsJudgedByItsTarget() throws {
        let (folder, _) = try requests(for: ["id_ed25519": keyBytes, "real.png": pngBytes])
        let base = URL(string: MarkdownAssetResolution.baseHref(forFolder: folder))!
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("pic.png"),
                                                   withDestinationURL: folder.appendingPathComponent("id_ed25519"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("alias.png"),
                                                   withDestinationURL: folder.appendingPathComponent("real.png"))

        XCTAssertNil(MarkdownAssetResolution.servableFile(for: URL(string: "pic.png", relativeTo: base)!.absoluteURL))
        let alias = MarkdownAssetResolution.servableFile(for: URL(string: "alias.png", relativeTo: base)!.absoluteURL)
        XCTAssertEqual(alias?.url.lastPathComponent, "real.png")
    }

    func testRelativePathFromSameDirectory() {
        let source = URL(fileURLWithPath: "/Users/me/notes/doc.md")
        let dest = URL(fileURLWithPath: "/Users/me/notes/image.png")
        XCTAssertEqual(
            MarkdownAssetResolution.relativePath(from: source, to: dest),
            "image.png"
        )
    }

    func testRelativePathToSubdirectory() {
        let source = URL(fileURLWithPath: "/Users/me/notes/doc.md")
        let dest = URL(fileURLWithPath: "/Users/me/notes/assets/image.png")
        XCTAssertEqual(
            MarkdownAssetResolution.relativePath(from: source, to: dest),
            "assets/image.png"
        )
    }

    func testRelativePathToParentDirectory() {
        let source = URL(fileURLWithPath: "/Users/me/notes/sub/doc.md")
        let dest = URL(fileURLWithPath: "/Users/me/notes/image.png")
        XCTAssertEqual(
            MarkdownAssetResolution.relativePath(from: source, to: dest),
            "../image.png"
        )
    }

    func testRelativePathBetweenSiblingDirectories() {
        let source = URL(fileURLWithPath: "/Users/me/notes/drafts/doc.md")
        let dest = URL(fileURLWithPath: "/Users/me/notes/assets/image.png")
        XCTAssertEqual(
            MarkdownAssetResolution.relativePath(from: source, to: dest),
            "../assets/image.png"
        )
    }

    func testRelativePathAcrossMultipleLevels() {
        let source = URL(fileURLWithPath: "/Users/me/notes/sub/deep/doc.md")
        let dest = URL(fileURLWithPath: "/Users/me/images/pic.png")
        XCTAssertEqual(
            MarkdownAssetResolution.relativePath(from: source, to: dest),
            "../../../images/pic.png"
        )
    }

    func testRelativePathReturnsNilForNonFileURLs() {
        let source = URL(fileURLWithPath: "/Users/me/doc.md")
        let dest = URL(string: "https://example.com/image.png")!
        XCTAssertNil(MarkdownAssetResolution.relativePath(from: source, to: dest))
    }

    func testMarkdownPathEncodesUnbalancedParenthesesInFilenames() {
        let markdown = URL(fileURLWithPath: "/Users/me/notes.md")
        let image = URL(fileURLWithPath: "/Users/me/assets/Trip ) & plan.png")
        XCTAssertEqual(
            MarkdownAssetResolution.markdownPath(for: image, from: markdown),
            "assets/Trip%20%29%20%26%20plan.png"
        )
    }

    func testReplacingImagePathPreservesAuthoredDimensions() {
        let markdown = "![Alt|221](old.png)\n\n![|221x140](old.png \"Title\")\n"
        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(in: markdown, from: "old.png", to: "new.png"),
            "![Alt|221](new.png)\n\n![|221x140](new.png \"Title\")\n"
        )
    }

    func testReplacingImagePathOnlyChangesInlineImageDestinations() {
        let markdown = "![one](notes-pictures/1.png)\n\n`notes-pictures/1.png`"
        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(
                in: markdown,
                from: "notes-pictures/1.png",
                to: "notes-pictures/renamed.png"
            ),
            "![one](notes-pictures/renamed.png)\n\n`notes-pictures/1.png`"
        )
    }

    func testReplacingImagePathUpdatesEveryMatchingImageAndLiteralCharacters() {
        let markdown = "![one](notes/$draft-pictures/1.png)\n![two](<notes/$draft-pictures/1.png>)"
        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(
                in: markdown,
                from: "notes/$draft-pictures/1.png",
                to: "notes/$draft-pictures/final.png"
            ),
            "![one](notes/$draft-pictures/final.png)\n![two](<notes/$draft-pictures/final.png>)"
        )
    }

    func testReplacingImagePathSupportsAngleDestinationWithSpaces() {
        let markdown = "![one](<notes-pictures/a b.png> \"caption\")"
        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(
                in: markdown,
                from: "notes-pictures/a%20b.png",
                to: "notes-pictures/hero%20shot.png"
            ),
            "![one](<notes-pictures/hero%20shot.png> \"caption\")"
        )
    }

    func testReplacingImagePathSupportsEscapedClosingParenthesis() {
        let markdown = "![one](notes-pictures/a\\)b.png \"caption\")"
        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(
                in: markdown,
                from: "notes-pictures/a%29b.png",
                to: "notes-pictures/hero%20shot.png"
            ),
            "![one](notes-pictures/hero%20shot.png \"caption\")"
        )
    }

    func testReplacingImagePathSupportsBalancedParentheses() {
        let markdown = "![one](notes-pictures/a(b).png \"caption\")"
        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(
                in: markdown,
                from: "notes-pictures/a%28b%29.png",
                to: "notes-pictures/hero%20shot.png"
            ),
            "![one](notes-pictures/hero%20shot.png \"caption\")"
        )
    }

    func testReplacingImagePathDoesNotChangeCodeExamples() {
        let markdown = """
        ![real](notes-pictures/1.png)

        `![inline](notes-pictures/1.png)`

        ```markdown
        ![fenced](notes-pictures/1.png)
        ```

            ![indented](notes-pictures/1.png)
        """

        XCTAssertEqual(
            MarkdownAssetResolution.replacingImagePath(
                in: markdown,
                from: "notes-pictures/1.png",
                to: "notes-pictures/renamed.png"
            ),
            """
            ![real](notes-pictures/renamed.png)

            `![inline](notes-pictures/1.png)`

            ```markdown
            ![fenced](notes-pictures/1.png)
            ```

                ![indented](notes-pictures/1.png)
            """
        )
    }
}
