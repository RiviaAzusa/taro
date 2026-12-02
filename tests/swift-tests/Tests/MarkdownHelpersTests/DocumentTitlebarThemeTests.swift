import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class DocumentTitlebarThemeTests: XCTestCase {
    func testOnlyBackgroundOverridesInTheActiveSchemeThemeTheTitlebar() {
        var colors = ThemeColorsSetting()
        colors.setHex("#112233", .codeBlockBackground, .light)
        XCTAssertFalse(DocumentTitlebarTheme.usesWindowBackground(
            colors: colors, scheme: .light, isFullScreen: false))

        colors.setHex("#FDF6E3", .windowBackground, .light)
        XCTAssertTrue(DocumentTitlebarTheme.usesWindowBackground(
            colors: colors, scheme: .light, isFullScreen: false))
        XCTAssertFalse(DocumentTitlebarTheme.usesWindowBackground(
            colors: colors, scheme: .dark, isFullScreen: false))
        XCTAssertFalse(DocumentTitlebarTheme.usesWindowBackground(
            colors: colors, scheme: .light, isFullScreen: true))
    }

    func testAppliesChromeForTheOSAndTheme() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: false)
        var colors = ThemeColorsSetting()
        colors.setHex("#FDF6E3", .windowBackground, .light)

        window.appearance = NSAppearance(named: .aqua)
        if #unavailable(macOS 26.0) {
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            DocumentTitlebarTheme.apply(to: window, colors: colors)
            XCTAssertFalse(window.titlebarAppearsTransparent)
            XCTAssertEqual(window.titlebarSeparatorStyle, .automatic)
            return
        }
        DocumentTitlebarTheme.apply(to: window, colors: colors)
        XCTAssertTrue(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titlebarSeparatorStyle, .none)

        window.appearance = NSAppearance(named: .darkAqua)
        DocumentTitlebarTheme.apply(to: window, colors: colors)
        XCTAssertFalse(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titlebarSeparatorStyle, .automatic)

        colors.setHex("#202530", .windowBackground, .dark)
        DocumentTitlebarTheme.apply(to: window, colors: colors)
        XCTAssertTrue(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titlebarSeparatorStyle, .none)

        DocumentTitlebarTheme.apply(to: window, colors: ThemeColorsSetting())
        XCTAssertFalse(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titlebarSeparatorStyle, .automatic)
    }
}
