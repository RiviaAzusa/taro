import XCTest
@testable import MarkdownHelpers

/// Where a click on a link goes: the rule that the web page and the
/// native page share.
final class MarkdownLinkTargetTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/Users/reader/Notes/Project")

    private func target(_ href: String, folder: URL? = URL(fileURLWithPath: "/Users/reader/Notes/Project")) -> MarkdownLinkTarget? {
        guard let url = MarkdownLinkTarget.url(forHref: href, assetBase: folder) else { return nil }
        return MarkdownLinkTarget.resolve(url, assetBase: folder)
    }

    func testAnAddressOfTheWebIsExternal() {
        XCTAssertEqual(target("https://example.com/a?b=1#c"), .external(URL(string: "https://example.com/a?b=1#c")!))
        XCTAssertEqual(target("mailto:someone@example.com"), .external(URL(string: "mailto:someone@example.com")!))
    }

    func testAFragmentIsAPlaceOfTheDocument() {
        XCTAssertEqual(target("#the-part"), .fragment("the-part"))
        XCTAssertEqual(target("#caf%C3%A9"), .fragment("café"))
        XCTAssertEqual(target("#part", folder: nil), .fragment("part"))
        // Only "#" is the top of the page, not the folder of the document.
        XCTAssertEqual(target("#"), .fragment(""))
        XCTAssertEqual(target("#", folder: nil), .fragment(""))
        XCTAssertEqual(target("other.md#"), .markdownFile(URL(fileURLWithPath: "/Users/reader/Notes/Project/other.md")))
    }

    func testARelativeMarkdownFileKeepsItsFragment() {
        XCTAssertEqual(target("other.md"), .markdownFile(URL(fileURLWithPath: "/Users/reader/Notes/Project/other.md")))
        let withPart = target("../Guide/setup.markdown#install")
        guard case .markdownFile(let file)? = withPart else { return XCTFail("\(String(describing: withPart))") }
        XCTAssertEqual(file.path, "/Users/reader/Notes/Guide/setup.markdown")
        XCTAssertEqual(file.fragment, "install")
        XCTAssertEqual(target("a%20note.md"), .markdownFile(URL(fileURLWithPath: "/Users/reader/Notes/Project/a note.md")))
        // An encoded fragment is encoded one time.
        guard case .markdownFile(let encoded)? = target("other.md#caf%C3%A9") else { return XCTFail("no file") }
        XCTAssertEqual(encoded.fragment, "caf%C3%A9")
        XCTAssertEqual(encoded.fragment?.removingPercentEncoding, "café")
    }

    func testAnotherFileOpensInTheSystem() {
        XCTAssertEqual(target("images/plan.pdf"), .file(URL(fileURLWithPath: "/Users/reader/Notes/Project/images/plan.pdf")))
    }

    func testAFileOfADocumentWithNoFolderAndAVendorFileDoNothing() {
        XCTAssertNil(target("other.md", folder: nil))
        XCTAssertNil(target("/__vendor/script.js"))
        XCTAssertNil(target("   "))
    }
}
