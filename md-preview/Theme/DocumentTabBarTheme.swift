import AppKit

/// macOS 26 draws the window tab bar as Liquid Glass: the track is a blurred
/// "subdued" material and the selected tab is a white glass capsule. AppKit
/// colors both from the system appearance, never from the window background,
/// so a themed window ends up with a cold gray strip and a pure white pill
/// across a warm page.
///
/// A theme that overrides the window background already makes the titlebar
/// transparent so the page shows through. The tab bar gets the same treatment
/// here: the track material is hidden and the selected tab's glass is tinted
/// toward the theme's secondary surface. Only public AppKit properties are
/// written — `isHidden` and `NSGlassEffectView.tintColor` — and the saved
/// values go back on restore, so Original keeps the native look.
///
/// AppKit builds the tab bar once per tab group and moves those same views
/// into whichever window is selected, re-showing parts of them on tab,
/// selection, and key-state changes. The controllers therefore share one
/// instance (`shared`), re-apply at window updates, and only the window that
/// currently hosts the bar restores it. Nothing is keyed on a private class:
/// the tab bar and its buttons are found by class name through
/// `NSClassFromString`, and an unfamiliar tree leaves the bar untouched.
@MainActor
final class DocumentTabBarTheme {
    static let shared = DocumentTabBarTheme()

    /// The capsule sits on the page, so it takes the theme's secondary
    /// surface — the one code blocks use — rather than the page color. Every
    /// built-in palette defines it a step away from the page background, in
    /// either direction.
    static func capsuleTint(colors: ThemeColorsSetting, scheme: ThemeColorScheme) -> NSColor {
        colors.color(.codeBlockBackground, scheme) ?? ThemeColorsSetting.defaultColor(.codeBlockBackground, scheme)
    }

    private struct Decoration {
        weak var view: NSView?
        let hidden: Bool
    }

    private struct Capsule {
        weak var view: NSView?
        let tintColor: NSColor?
    }

    private var decorations: [ObjectIdentifier: Decoration] = [:]
    private var capsules: [ObjectIdentifier: Capsule] = [:]

    private static let tabBarClass: AnyClass? = NSClassFromString("NSTabBar")
    private static let tabButtonClass: AnyClass? = NSClassFromString("NSTabButton")

    func update(window: NSWindow, colors: ThemeColorsSetting) {
        guard #available(macOS 26.0, *), let root = window.contentView?.superview else { return }
        let scheme: ThemeColorScheme = window.effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        if DocumentTitlebarTheme.usesWindowBackground(colors: colors, scheme: scheme,
                                                      isFullScreen: window.styleMask.contains(.fullScreen)) {
            apply(to: root, tint: Self.capsuleTint(colors: colors, scheme: scheme))
        } else {
            restore(in: root)
        }
    }

    /// The bar is titlebar chrome, so the content view's subtree — the whole
    /// document — is skipped on the way down: this runs at every window update.
    func apply(to root: NSView, tint color: NSColor) {
        guard #available(macOS 26.0, *),
              let tabBarClass = Self.tabBarClass, let tabButtonClass = Self.tabButtonClass,
              let tabBar = Self.first(in: root, isKindOf: tabBarClass, skipping: root.window?.contentView),
              let strip = Self.first(in: tabBar, isKindOf: NSScrollView.self) else { return }
        let buttons = Self.all(in: tabBar, isKindOf: tabButtonClass)
        let tabs = buttons.filter(Self.isTab)
        guard !tabs.isEmpty else { return }

        // The content is whatever holds a tab button. AppKit lays the buttons
        // out beside the scroll strip that clips them, so the strip alone is
        // not the content; every view from the strip up to the bar that holds
        // no button is the track material and its outline.
        var decorations: [NSView] = []
        var cursor = strip
        while let parent = cursor.superview {
            decorations += parent.subviews.filter {
                $0 !== cursor && !Self.holdsButton($0, tabButtonClass) && !($0 is NSScrollView)
            }
            if parent === tabBar { break }
            cursor = parent
        }
        decorations.forEach(hide)

        // Tabs are radio buttons to accessibility: value 1 is the selected tab,
        // whose glass is the capsule. The other tabs stay clear glass; the
        // add-tab control, whether or not it is a tab button, takes the tint.
        for button in tabs {
            let selected = (button.accessibilityValue() as? NSNumber)?.boolValue == true
            for glass in Self.all(in: button, isKindOf: NSGlassEffectView.self) {
                if selected { tint(glass, color) } else { untint(glass) }
            }
        }
        for glass in Self.all(in: tabBar, isKindOf: NSGlassEffectView.self)
        where !tabs.contains(where: { Self.contains($0, glass) }) {
            tint(glass, color)
        }

        // A rebuilt bar leaves stale entries behind; AppKit may also re-show a
        // view that is no longer decoration, so put those back too. Entries of
        // another tab group's bar (the instance is shared) are left alone.
        let current = Set(decorations.map(ObjectIdentifier.init))
        for id in Array(self.decorations.keys)
        where !current.contains(id) && Self.isOrphan(self.decorations[id]?.view, under: root) {
            show(id)
        }
        for id in Array(capsules.keys) where capsules[id]?.view == nil { capsules.removeValue(forKey: id) }
    }

    /// Restores the views under `root`. Only the window hosting the tab bar
    /// may call this at runtime: the bar's views move between the windows of
    /// a group, and another window restoring them would undo its theme.
    func restore(in root: NSView) {
        for id in Array(decorations.keys) where Self.isUnder(root, decorations[id]?.view) { show(id) }
        for id in Array(capsules.keys) where Self.isUnder(root, capsules[id]?.view) { untint(id) }
    }

    func restore() {
        for id in Array(decorations.keys) { show(id) }
        for id in Array(capsules.keys) { untint(id) }
    }

    private func hide(_ view: NSView) {
        let id = ObjectIdentifier(view)
        if decorations[id]?.view !== view {
            decorations[id] = Decoration(view: view, hidden: view.isHidden)
        }
        if !view.isHidden { view.isHidden = true }
    }

    private func show(_ id: ObjectIdentifier) {
        guard let saved = decorations.removeValue(forKey: id), let view = saved.view else { return }
        if view.isHidden != saved.hidden { view.isHidden = saved.hidden }
    }

    private func tint(_ view: NSView, _ tint: NSColor) {
        let id = ObjectIdentifier(view)
        if capsules[id]?.view !== view {
            capsules[id] = Capsule(view: view, tintColor: Self.tintColor(of: view))
        }
        Self.setTintColor(tint, on: view)
    }

    private func untint(_ view: NSView) { untint(ObjectIdentifier(view)) }

    private func untint(_ id: ObjectIdentifier) {
        guard let saved = capsules.removeValue(forKey: id), let view = saved.view else { return }
        Self.setTintColor(saved.tintColor, on: view)
    }

    private static func tintColor(of view: NSView) -> NSColor? {
        guard #available(macOS 26.0, *), let glass = view as? NSGlassEffectView else { return nil }
        return glass.tintColor
    }

    private static func setTintColor(_ color: NSColor?, on view: NSView) {
        guard #available(macOS 26.0, *), let glass = view as? NSGlassEffectView,
              glass.tintColor != color else { return }
        glass.tintColor = color
    }

    private static func contains(_ view: NSView, _ target: NSView) -> Bool {
        view === target || view.subviews.contains { contains($0, target) }
    }

    /// A gone view is this root's to forget; a live one only if it still
    /// lives under this window's frame (another tab group's bar is not).
    private static func isOrphan(_ view: NSView?, under root: NSView) -> Bool {
        view.map { contains(root, $0) } ?? true
    }

    private static func isUnder(_ root: NSView, _ view: NSView?) -> Bool {
        view.map { contains(root, $0) } ?? false
    }

    private static func isTab(_ button: NSView) -> Bool {
        button.accessibilityRole() == .radioButton
    }

    private static func holdsButton(_ view: NSView, _ tabButtonClass: AnyClass) -> Bool {
        first(in: view, isKindOf: tabButtonClass) != nil
    }

    private static func first(in view: NSView, isKindOf cls: AnyClass, skipping skipped: NSView? = nil) -> NSView? {
        if view === skipped { return nil }
        if view.isKind(of: cls) { return view }
        for subview in view.subviews {
            if let found = first(in: subview, isKindOf: cls, skipping: skipped) { return found }
        }
        return nil
    }

    private static func all(in view: NSView, isKindOf cls: AnyClass) -> [NSView] {
        var found: [NSView] = view.isKind(of: cls) ? [view] : []
        for subview in view.subviews { found += all(in: subview, isKindOf: cls) }
        return found
    }
}
