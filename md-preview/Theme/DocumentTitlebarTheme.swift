import AppKit

@MainActor
enum DocumentTitlebarTheme {
    static func usesWindowBackground(colors: ThemeColorsSetting, scheme: ThemeColorScheme,
                                     isFullScreen: Bool) -> Bool {
        colors.hasWindowBackgroundOverride(for: scheme) && !isFullScreen
    }

    static func apply(to window: NSWindow, colors: ThemeColorsSetting) {
        guard #available(macOS 26.0, *) else {
            window.titlebarAppearsTransparent = false
            window.titlebarSeparatorStyle = .automatic
            return
        }
        let scheme: ThemeColorScheme = window.effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        let themed = usesWindowBackground(colors: colors, scheme: scheme,
                                         isFullScreen: window.styleMask.contains(.fullScreen))
        let separator: NSTitlebarSeparatorStyle = themed ? .none : .automatic
        if window.titlebarAppearsTransparent != themed {
            window.titlebarAppearsTransparent = themed
        }
        if window.titlebarSeparatorStyle != separator {
            window.titlebarSeparatorStyle = separator
        }
    }
}
