import AppKit

@MainActor
enum DocumentTitlebarTheme {
    static func usesWindowBackground(colors: ThemeColorsSetting, scheme: ThemeColorScheme,
                                     isFullScreen: Bool,
                                     surface: ThemeSurfaceSetting = ThemeSurfaceSetting()) -> Bool {
        guard !isFullScreen else { return false }
        return surface.usesGlassBackdrop || colors.hasWindowBackgroundOverride(for: scheme)
    }

    static func apply(to window: NSWindow, colors: ThemeColorsSetting,
                      surface: ThemeSurfaceSetting = ThemeSurfaceSetting()) {
        let isFullScreen = window.styleMask.contains(.fullScreen)
        if surface.usesGlassBackdrop && !isFullScreen {
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
            return
        }
        guard #available(macOS 26.0, *) else {
            window.titlebarAppearsTransparent = false
            window.titlebarSeparatorStyle = .automatic
            return
        }
        let scheme: ThemeColorScheme = window.effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        let themed = usesWindowBackground(colors: colors, scheme: scheme,
                                         isFullScreen: isFullScreen, surface: surface)
        let separator: NSTitlebarSeparatorStyle = isFullScreen ? .automatic : .none
        if window.titlebarAppearsTransparent != themed {
            window.titlebarAppearsTransparent = themed
        }
        if window.titlebarSeparatorStyle != separator {
            window.titlebarSeparatorStyle = separator
        }
    }
}
