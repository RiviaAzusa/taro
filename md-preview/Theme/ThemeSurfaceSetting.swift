//
//  ThemeSurfaceSetting.swift
//  md-preview
//
//  Document window backdrop material: opaque solid fill or native behind-window
//  Liquid Glass with adjustable opacity.
//

import AppKit

nonisolated enum ThemeSurfaceStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case solid
    case glass

    var id: String { rawValue }

    var usesGlassBackdrop: Bool { self == .glass }
}

nonisolated struct ThemeSurfaceSetting: Equatable, Codable, Sendable {

    static let defaultGlassOpacity = 0.56
    static let glassOpacityRange = 0.18...0.92

    var style: ThemeSurfaceStyle = .solid
    var glassOpacity: Double = defaultGlassOpacity

    init(style: ThemeSurfaceStyle = .solid,
         glassOpacity: Double = defaultGlassOpacity) {
        self.style = style
        self.glassOpacity = Self.clampOpacity(glassOpacity)
    }

    var usesGlassBackdrop: Bool { style.usesGlassBackdrop }

    var isDefault: Bool { self == Self() }

    // MARK: - Persistence

    private enum Key {
        static let style = "MarkdownPreview.themeSurface.style"
        static let glassOpacity = "MarkdownPreview.themeSurface.glassOpacity"
    }

    static var current: Self {
        get { read(from: .standard) }
        set { write(newValue, to: .standard) }
    }

    static func read(from defaults: UserDefaults?) -> Self {
        guard let defaults else { return Self() }
        let style = defaults.string(forKey: Key.style)
            .flatMap(ThemeSurfaceStyle.init(rawValue:)) ?? .solid
        let opacity = (defaults.object(forKey: Key.glassOpacity) as? NSNumber)?.doubleValue
            ?? defaultGlassOpacity
        return Self(style: style, glassOpacity: opacity)
    }

    static func write(_ setting: Self, to defaults: UserDefaults?) {
        guard let defaults else { return }
        store(setting.style == .solid ? nil : setting.style.rawValue, forKey: Key.style, in: defaults)
        let clamped = clampOpacity(setting.glassOpacity)
        store(abs(clamped - defaultGlassOpacity) < 0.001 ? nil : clamped, forKey: Key.glassOpacity, in: defaults)
    }

    private static func store(_ value: Any?, forKey key: String, in defaults: UserDefaults) {
        if let value { defaults.set(value, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    static func clampOpacity(_ value: Double) -> Double {
        min(max(value, glassOpacityRange.lowerBound), glassOpacityRange.upperBound)
    }

    // MARK: - CSS Generation

    /// Combines the palette's CSS variable overrides with transparent canvas
    /// rules when behind-window glass is active. Returns `colors.editorOverrideCSS`
    /// unchanged for solid themes or when transparency is reduced.
    func combinedEditorCSS(colors: ThemeColorsSetting, reduceTransparency: Bool = false) -> String {
        let base = colors.editorOverrideCSS
        let extra = surfaceCSS(reduceTransparency: reduceTransparency)
        if base.isEmpty { return extra }
        if extra.isEmpty { return base }
        return "\(base)\n\(extra)"
    }

    func surfaceCSS(reduceTransparency: Bool = false) -> String {
        guard style == .glass, !reduceTransparency else { return "" }
        return """
        :root:not([data-export="pdf"]) body {
          background: transparent !important;
        }
        :root:not([data-export="pdf"]) .tiptap pre {
          background: color-mix(in srgb, var(--code-bg) 52%, transparent);
          border-color: color-mix(in srgb, var(--text) 12%, transparent);
        }
        :root:not([data-export="pdf"]) .tiptap :not(pre) > code {
          background: color-mix(in srgb, var(--code-bg) 58%, transparent);
          border-color: color-mix(in srgb, var(--text) 11%, transparent);
        }
        :root:not([data-export="pdf"]) .tiptap blockquote::before {
          background: color-mix(in srgb, var(--text) 24%, transparent);
        }
        """
    }
}
