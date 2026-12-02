import AppKit
import XCTest
@testable import MarkdownHelpers

/// Runs against the real `NSTabBar` that AppKit builds for a tab group. The
/// windows stay off screen: `addTabbedWindow` alone builds the tab bar in the
/// selected window's theme frame, so nothing here orders a window front. The
/// windows are left to ARC like the other window tests: closing a tabbed
/// window tears the group down asynchronously and crashes the xctest process.
@MainActor
final class DocumentTabBarThemeTests: XCTestCase {
    private static let tabBarClass: AnyClass? = NSClassFromString("NSTabBar")
    private static let tabButtonClass: AnyClass? = NSClassFromString("NSTabButton")

    private var calm: ThemeColorsSetting {
        var colors = ThemeColorsSetting()
        colors.setHex("#FBF6E8", .windowBackground, .light)
        colors.setHex("#F6EDDB", .codeBlockBackground, .light)
        return colors
    }

    private var dusk: ThemeColorsSetting {
        var colors = ThemeColorsSetting()
        colors.setHex("#0C3742", .windowBackground, .dark)
        colors.setHex("#103E49", .codeBlockBackground, .dark)
        return colors
    }

    private func makeWindow(_ title: String, appearance: NSAppearance.Name = .aqua) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.tabbingIdentifier = "DocumentTabBarThemeTests"
        window.tabbingMode = .preferred
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: appearance)
        window.title = title
        return window
    }

    /// Two tabbed windows; the first one is selected and hosts the tab bar.
    /// The tab group retains the second window.
    private func makeTabGroup(appearance: NSAppearance.Name = .aqua) -> (NSWindow, NSWindow) {
        let host = makeWindow("A", appearance: appearance)
        let other = makeWindow("B", appearance: appearance)
        host.addTabbedWindow(other, ordered: .above)
        return (host, other)
    }

    private func all(_ view: NSView, isKindOf cls: AnyClass?) -> [NSView] {
        guard let cls else { return [] }
        var found: [NSView] = view.isKind(of: cls) ? [view] : []
        for subview in view.subviews { found += all(subview, isKindOf: cls) }
        return found
    }

    private func first(_ view: NSView, isKindOf cls: AnyClass?) -> NSView? {
        all(view, isKindOf: cls).first
    }

    private func contains(_ view: NSView, _ target: NSView) -> Bool {
        view === target || view.subviews.contains { contains($0, target) }
    }

    private func themeFrame(_ window: NSWindow) throws -> NSView {
        guard let frame = window.contentView?.superview else { throw XCTSkip("No theme frame") }
        return frame
    }

    private func tabBar(in window: NSWindow) throws -> NSView {
        guard let bar = first(try themeFrame(window), isKindOf: Self.tabBarClass) else {
            throw XCTSkip("This AppKit builds no NSTabBar for a tabbed window")
        }
        return bar
    }

    /// The track material and outline: the siblings along the scroll strip's
    /// chain up to the bar that hold no tab button.
    private func decorations(of bar: NSView) -> [NSView] {
        guard let strip = first(bar, isKindOf: NSScrollView.self) else { return [] }
        var result: [NSView] = []
        var cursor = strip
        while let parent = cursor.superview {
            result += parent.subviews.filter {
                $0 !== cursor && first($0, isKindOf: Self.tabButtonClass) == nil && !($0 is NSScrollView)
            }
            if parent === bar { break }
            cursor = parent
        }
        return result
    }

    private func selectedButton(in bar: NSView) -> NSView? {
        all(bar, isKindOf: Self.tabButtonClass)
            .first { ($0.accessibilityValue() as? NSNumber)?.boolValue == true }
    }

    private func glassTint(_ view: NSView) -> NSColor? {
        guard #available(macOS 26.0, *), let glass = first(view, isKindOf: NSGlassEffectView.self) else { return nil }
        return (glass as! NSGlassEffectView).tintColor
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }

    private func setTabBarVisible(_ visible: Bool, in window: NSWindow) {
        if let tabGroup = window.tabGroup, tabGroup.isTabBarVisible != visible {
            window.toggleTabBar(nil)
            settle()
        }
        XCTAssertEqual(window.tabGroup?.isTabBarVisible, visible)
    }

    private func skipUnlessSupported() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Liquid Glass tab bar requires macOS 26") }
        guard Self.tabBarClass != nil, Self.tabButtonClass != nil else {
            throw XCTSkip("This AppKit has no NSTabBar / NSTabButton")
        }
    }

    // MARK: -

    func testThemedWindowHidesTrackMaterialAndTintsSelectedCapsule() throws {
        try skipUnlessSupported()
        let (host, _) = makeTabGroup()
        let bar = try tabBar(in: host)
        let material = decorations(of: bar)
        XCTAssertFalse(material.isEmpty, "Expected a track material around the tab strip")
        XCTAssertTrue(material.allSatisfy { !$0.isHidden })
        let strip = try XCTUnwrap(first(bar, isKindOf: NSScrollView.self))
        let selected = try XCTUnwrap(selectedButton(in: bar))
        let unselected = try XCTUnwrap(all(bar, isKindOf: Self.tabButtonClass).first { $0 !== selected })
        XCTAssertNil(glassTint(selected))
        XCTAssertNil(glassTint(unselected))

        DocumentTabBarTheme().update(window: host, colors: calm)

        XCTAssertTrue(material.allSatisfy(\.isHidden), "Track material should give way to the page")
        XCTAssertFalse(strip.isHidden)
        for button in all(bar, isKindOf: Self.tabButtonClass) {
            XCTAssertFalse(button.isHidden)
            var ancestor = button.superview
            while let view = ancestor, view !== bar { XCTAssertFalse(view.isHidden); ancestor = view.superview }
        }
        XCTAssertEqual(glassTint(selected), DocumentTabBarTheme.capsuleTint(colors: calm, scheme: .light))
        XCTAssertNil(glassTint(unselected), "Only the selected tab is a capsule")
    }

    func testOriginalRestoresEverySavedValue() throws {
        try skipUnlessSupported()
        let (host, _) = makeTabGroup()
        let bar = try tabBar(in: host)
        let material = decorations(of: bar)
        // A view AppKit hides itself must come back hidden, not blindly shown.
        let appKitHidden = try XCTUnwrap(material.first)
        appKitHidden.isHidden = true
        let selected = try XCTUnwrap(selectedButton(in: bar))
        let theme = DocumentTabBarTheme()

        theme.update(window: host, colors: calm)
        XCTAssertTrue(material.allSatisfy(\.isHidden))
        XCTAssertNotNil(glassTint(selected))

        theme.update(window: host, colors: ThemeColorsSetting())
        for view in material {
            XCTAssertEqual(view.isHidden, view === appKitHidden, "Original must restore each view's own value")
        }
        XCTAssertNil(glassTint(selected))
    }

    func testMovingTheBarToAnotherWindowKeepsTheOriginals() throws {
        try skipUnlessSupported()
        let (host, other) = makeTabGroup()
        let theme = DocumentTabBarTheme()
        theme.update(window: host, colors: calm)
        let bar = try tabBar(in: host)
        let selectedA = try XCTUnwrap(selectedButton(in: bar))
        let otherA = try XCTUnwrap(all(bar, isKindOf: Self.tabButtonClass).first { $0 !== selectedA })
        let material = decorations(of: bar)
        XCTAssertTrue(material.allSatisfy(\.isHidden))

        // Selecting B moves the same views into B's theme frame.
        host.tabGroup?.selectedWindow = other
        settle()
        XCTAssertNil(first(try themeFrame(host), isKindOf: Self.tabBarClass), "The bar follows the selected window")
        XCTAssertTrue(contains(try themeFrame(other), bar))
        theme.update(window: other, colors: calm)
        XCTAssertTrue(material.allSatisfy(\.isHidden))
        XCTAssertEqual((otherA.accessibilityValue() as? NSNumber)?.boolValue, true)
        XCTAssertNotNil(glassTint(otherA))
        XCTAssertNil(glassTint(selectedA), "The previously selected tab goes back to clear glass")

        // A window without the bar restores nothing; the host restores all.
        theme.update(window: host, colors: ThemeColorsSetting())
        XCTAssertTrue(material.allSatisfy(\.isHidden))
        XCTAssertNotNil(glassTint(otherA))
        theme.update(window: other, colors: ThemeColorsSetting())
        XCTAssertTrue(material.allSatisfy { !$0.isHidden })
        XCTAssertNil(glassTint(otherA))
        XCTAssertNil(glassTint(selectedA))
    }

    func testDarkSchemeTintsWithTheDarkSurface() throws {
        try skipUnlessSupported()
        let (host, _) = makeTabGroup(appearance: .darkAqua)
        let bar = try tabBar(in: host)
        let selected = try XCTUnwrap(selectedButton(in: bar))
        let theme = DocumentTabBarTheme()

        theme.update(window: host, colors: dusk)
        XCTAssertEqual(glassTint(selected), ThemeColorsSetting.color(fromHex: "#103E49"))
        XCTAssertTrue(decorations(of: bar).allSatisfy(\.isHidden))

        // A light-only override leaves dark chrome native.
        theme.update(window: host, colors: calm)
        XCTAssertNil(glassTint(selected))
        XCTAssertTrue(decorations(of: bar).allSatisfy { !$0.isHidden })
    }

    func testSingleWindowWithShownTabBarIsThemedAndRestored() throws {
        try skipUnlessSupported()
        let window = makeWindow("Solo")
        setTabBarVisible(false, in: window)
        defer { setTabBarVisible(false, in: window) }
        setTabBarVisible(true, in: window)
        XCTAssertEqual(window.tabGroup?.windows.count, 1)
        let bar = try XCTUnwrap(first(try themeFrame(window), isKindOf: Self.tabBarClass))
        let material = decorations(of: bar)
        XCTAssertFalse(material.isEmpty)
        let selected = try XCTUnwrap(selectedButton(in: bar))
        let theme = DocumentTabBarTheme()

        theme.update(window: window, colors: calm)
        XCTAssertTrue(material.allSatisfy(\.isHidden))
        XCTAssertEqual(glassTint(selected), DocumentTabBarTheme.capsuleTint(colors: calm, scheme: .light))

        theme.update(window: window, colors: ThemeColorsSetting())
        XCTAssertTrue(material.allSatisfy { !$0.isHidden })
        XCTAssertNil(glassTint(selected))
    }

    func testSingleWindowTabBarRestoresOriginalWhenShownAgain() throws {
        try skipUnlessSupported()
        let window = makeWindow("Solo")
        defer { setTabBarVisible(false, in: window) }
        setTabBarVisible(true, in: window)
        let bar = try XCTUnwrap(first(try themeFrame(window), isKindOf: Self.tabBarClass))
        let material = decorations(of: bar)
        let theme = DocumentTabBarTheme()
        theme.update(window: window, colors: calm)
        XCTAssertTrue(material.allSatisfy(\.isHidden))

        setTabBarVisible(false, in: window)
        XCTAssertNil(first(try themeFrame(window), isKindOf: Self.tabBarClass))

        setTabBarVisible(true, in: window)
        let shown = try XCTUnwrap(first(try themeFrame(window), isKindOf: Self.tabBarClass))
        let selected = try XCTUnwrap(selectedButton(in: shown))
        theme.update(window: window, colors: ThemeColorsSetting())
        XCTAssertTrue(decorations(of: shown).allSatisfy { !$0.isHidden })
        XCTAssertNil(glassTint(selected))
    }

    func testCapsuleTintFallsBackToTheDefaultSurface() {
        var colors = ThemeColorsSetting()
        colors.setHex("#FBF6E8", .windowBackground, .light)
        XCTAssertEqual(DocumentTabBarTheme.capsuleTint(colors: colors, scheme: .light),
                       ThemeColorsSetting.defaultColor(.codeBlockBackground, .light))
        colors.setHex("#F6EDDB", .codeBlockBackground, .light)
        XCTAssertEqual(DocumentTabBarTheme.capsuleTint(colors: colors, scheme: .light),
                       ThemeColorsSetting.color(fromHex: "#F6EDDB"))
    }

    func testAppKitReshownMaterialIsHiddenAgainWithoutLosingTheOriginal() throws {
        try skipUnlessSupported()
        let (host, _) = makeTabGroup()
        let bar = try tabBar(in: host)
        let material = decorations(of: bar)
        let theme = DocumentTabBarTheme()
        theme.update(window: host, colors: calm)
        // AppKit re-shows parts of the material on tab and key-state changes.
        material.first?.isHidden = false
        theme.update(window: host, colors: calm)
        XCTAssertTrue(material.allSatisfy(\.isHidden))
        theme.update(window: host, colors: ThemeColorsSetting())
        XCTAssertTrue(material.allSatisfy { !$0.isHidden })
    }

    func testRebuiltBarIsThemedAndForgottenViewsAreDropped() throws {
        try skipUnlessSupported()
        let (host, _) = makeTabGroup()
        let theme = DocumentTabBarTheme()
        theme.update(window: host, colors: calm)
        let bar = try tabBar(in: host)

        let third = makeWindow("C")
        host.addTabbedWindow(third, ordered: .above)
        settle()
        XCTAssertTrue(contains(try themeFrame(host), bar))
        theme.update(window: host, colors: calm)
        let selected = try XCTUnwrap(selectedButton(in: bar))
        XCTAssertNotNil(glassTint(selected))
        XCTAssertTrue(decorations(of: bar).allSatisfy(\.isHidden))

        host.tabGroup?.removeWindow(third)
        settle()
        theme.update(window: host, colors: ThemeColorsSetting())
        for button in all(bar, isKindOf: Self.tabButtonClass) { XCTAssertNil(glassTint(button)) }
        XCTAssertTrue(decorations(of: bar).allSatisfy { !$0.isHidden })
    }
}
