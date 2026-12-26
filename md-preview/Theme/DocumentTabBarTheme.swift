import AppKit

enum DocumentTabBarTheme {
    static func capsuleTint(colors: ThemeColorsSetting, scheme: ThemeColorScheme,
                            surface: ThemeSurfaceSetting = ThemeSurfaceSetting()) -> NSColor {
        if surface.usesGlassBackdrop {
            return scheme == .dark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.08)
        }
        return colors.color(.codeBlockBackground, scheme) ?? ThemeColorsSetting.defaultColor(.codeBlockBackground, scheme)
    }
}
