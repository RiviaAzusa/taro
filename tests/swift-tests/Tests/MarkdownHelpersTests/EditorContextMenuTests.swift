import AppKit
import XCTest
@testable import MarkdownHelpers

final class EditorContextMenuTests: XCTestCase {
    private func menu(_ mode: ContextMenuEditorMode, _ hit: ContextMenuHitTarget = .canvas,
                      selection: Bool = false, local: Bool = false) -> [[ContextMenuItemID]] {
        let context = ContextMenuContext(surface: .editorCanvas, fileURL: local ? URL(fileURLWithPath: "/tmp/a.md") : nil,
                                         editorMode: mode, hasSelection: selection, hitTarget: hit)
        return ContextMenuResolution.resolve(context: context, blueprint: .editor(
            context, localMarkdown: local, localImage: local, linked: local
        )).itemIDsBySection
    }

    func testTextAndCanvas() {
        XCTAssertEqual(menu(.richText), [[.paste, .pasteAsPlainText], [.insert], [.editMode]])
        XCTAssertEqual(menu(.richText, selection: true),
                       [[.cut, .copy, .copyAsPlainText, .paste], [.format, .addLink], [.findSelection]])
        XCTAssertEqual(menu(.richText, selection: true, local: true)[1], [.format, .editLink, .removeLink])
        XCTAssertEqual(menu(.readOnly, selection: true), [[.copy, .copyAsPlainText], [.findSelection]])
        XCTAssertEqual(menu(.readOnly, local: true), [[.editMode], [.openWithExternalEditor, .showInFinder, .copyPath]])
        XCTAssertEqual(menu(.markdownSource), [[.paste, .selectAll], [.editMode]])
        XCTAssertEqual(menu(.markdownSource, selection: true), [[.cut, .copy, .paste], [.findSelection]])
    }

    func testSpecialTargets() {
        XCTAssertEqual(menu(.richText, .link, local: true), [[.openLink, .openInNewTab], [.editLink, .copyLinkAddress, .removeLink]])
        XCTAssertEqual(menu(.richText, .image), [[.adjustImageSize, .copyImage, .copyImagePath], [.deleteImage]])
        XCTAssertEqual(menu(.richText, .codeBlock), [[.copyCode, .changeCodeLanguage, .toggleCodeWrapping], [.deleteCodeBlock]])
        XCTAssertEqual(menu(.richText, .mermaid), [[.copyMermaidAsImage, .copyMermaidSource, .editMermaid], [.deleteMermaid]])
        XCTAssertEqual(menu(.readOnly, .link), [[.openLink], [.copyLinkAddress]])
        XCTAssertEqual(menu(.readOnly, .image, local: true), [[.copyImage, .copyImagePath, .showInFinder]])
        XCTAssertEqual(menu(.readOnly, .codeBlock), [[.copyCode]])
        XCTAssertEqual(menu(.readOnly, .mermaid), [[.copyMermaidAsImage, .copyMermaidSource]])
    }

    func testWebKitWhitelist() {
        XCTAssertTrue(WebKitMenuItem.allowed("forwardContextMenuAction:", tag: 15, editable: true, selected: false))
        for tag in [13, 17, 18] {
            XCTAssertFalse(WebKitMenuItem.allowed("forwardContextMenuAction:", tag: tag, editable: true, selected: true))
        }
        for key in ["LookUp", "Translate"] {
            XCTAssertTrue(WebKitMenuItem.allowed("WKMenuItemIdentifier" + key, editable: false, selected: true))
            XCTAssertFalse(WebKitMenuItem.allowed("WKMenuItemIdentifier" + key, editable: true, selected: false))
        }
        XCTAssertTrue(WebKitMenuItem.allowed("WKMenuItemIdentifierSpellingGuess", editable: true, selected: false))
        XCTAssertFalse(WebKitMenuItem.allowed("WKMenuItemIdentifierSpellingGuess", editable: false, selected: true))
        for key in [nil, "WKMenuItemIdentifierSearchWeb", "WKMenuItemIdentifierShareMenu", "LookUp", "WKMenuItemIdentifierSpellingMenu"] {
            XCTAssertFalse(WebKitMenuItem.allowed(key, editable: true, selected: true))
        }
    }
}
