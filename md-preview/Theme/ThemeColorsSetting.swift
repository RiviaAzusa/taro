//
//  ThemeColorsSetting.swift
//  md-preview
//
//  User-chosen theme color overrides. Each color is stored per appearance
//  (light/dark) as a "#RRGGBB" hex string in the app defaults —
//  the same suite AppearanceMode uses — and the key is removed at the default
//  value, so "not customized" and "default" stay one state. The slots are a
//  deliberately small first set; presets and more slots build on top of the
//  same storage.
//

import AppKit

nonisolated enum ThemeColorScheme: String, CaseIterable, Codable, Sendable {
    case light
    case dark
}

nonisolated enum ThemeColorSlot: String, CaseIterable, Codable, Sendable {
    /// The whole document window: the native window background, the surface
    /// behind the rendered page, and the gutters beside the centered column.
    case windowBackground
    /// The edit-mode page background.
    case editorBackground
    /// Code blocks, inline code, and the surfaces that derive from
    /// `--code-bg` (mermaid figures, frontmatter card).
    case codeBlockBackground
    /// Body text in the preview and the editor — the `--text` variable.
    /// Headings and secondary text derive from it; syntax highlighting
    /// keeps its own colors.
    case textColor
    /// Links in the preview and the editor — the `--link` variable. This is
    /// the theme's primary accent.
    case linkColor
}

nonisolated struct ThemeColorsSetting: Equatable, Codable, Sendable {

    /// "#RRGGBB" per scheme and slot. A missing entry means the default.
    private var values: [ThemeColorScheme: [ThemeColorSlot: String]] = [:]

    init() {}

    // MARK: - Persistence

    static func defaultsKey(_ scheme: ThemeColorScheme, _ slot: ThemeColorSlot) -> String {
        "MarkdownPreview.themeColor.\(scheme.rawValue).\(slot.rawValue)"
    }

    static var current: Self {
        get { read(from: .standard) }
        set { write(newValue, to: .standard) }
    }

    static func read(from defaults: UserDefaults?) -> Self {
        var setting = Self()
        guard let defaults else { return setting }
        for scheme in ThemeColorScheme.allCases {
            for slot in ThemeColorSlot.allCases {
                guard let raw = defaults.string(forKey: defaultsKey(scheme, slot)),
                      let hex = Self.sanitizedHexColor(raw) else { continue }
                setting.values[scheme, default: [:]][slot] = hex
            }
        }
        return setting
    }

    static func write(_ setting: Self, to defaults: UserDefaults?) {
        guard let defaults else { return }
        for scheme in ThemeColorScheme.allCases {
            for slot in ThemeColorSlot.allCases {
                let key = defaultsKey(scheme, slot)
                if let hex = setting.hexValue(slot, scheme) {
                    defaults.set(hex, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
    }

    // MARK: - Values

    var isCustomized: Bool {
        values.values.contains { !$0.isEmpty }
    }

    /// True when either scheme overrides the window background. UI-level
    /// checks (Settings rows, preset equality) use this; chrome treatment
    /// must use the per-scheme variant below so a light-only override does
    /// not activate broken dark chrome.
    var hasWindowBackgroundOverride: Bool {
        hexValue(.windowBackground, .light) != nil
            || hexValue(.windowBackground, .dark) != nil
    }

    /// The chrome gate: whether the ACTIVE scheme has a window background
    /// override. Suppressing system chrome without a tint to replace it
    /// exposes the stock fills.
    func hasWindowBackgroundOverride(for scheme: ThemeColorScheme) -> Bool {
        hexValue(.windowBackground, scheme) != nil
    }

    func hexValue(_ slot: ThemeColorSlot, _ scheme: ThemeColorScheme) -> String? {
        values[scheme]?[slot]
    }

    func color(_ slot: ThemeColorSlot, _ scheme: ThemeColorScheme) -> NSColor? {
        hexValue(slot, scheme).flatMap(Self.color(fromHex:))
    }

    /// Stores a sanitized hex value directly — the preset path. Unlike
    /// `setColor`, a value equal to the default is kept; presets pin their
    /// palette explicitly.
    mutating func setHex(_ hex: String?,
                         _ slot: ThemeColorSlot,
                         _ scheme: ThemeColorScheme) {
        guard let sanitized = Self.sanitizedHexColor(hex) else {
            values[scheme]?[slot] = nil
            return
        }
        values[scheme, default: [:]][slot] = sanitized
    }

    /// Stores a picked color; picking the default color clears the override
    /// so the slot follows the app defaults again.
    mutating func setColor(_ color: NSColor,
                           _ slot: ThemeColorSlot,
                           _ scheme: ThemeColorScheme) {
        guard let hex = Self.hexString(from: color) else { return }
        if hex == Self.hexString(from: Self.defaultColor(slot, scheme)) {
            values[scheme]?[slot] = nil
        } else {
            values[scheme, default: [:]][slot] = hex
        }
    }

    /// What the slot renders as when no override is stored — shown as the
    /// color well's initial swatch.
    static func defaultColor(_ slot: ThemeColorSlot, _ scheme: ThemeColorScheme) -> NSColor {
        switch (slot, scheme) {
        case (.windowBackground, .light):
            // DocumentBackgroundView paints the light page white.
            return .white
        case (.windowBackground, .dark):
            return NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 28 / 255, alpha: 1)
        case (.editorBackground, .light):
            // The transparent editor uses the document's default background.
            return .white
        case (.editorBackground, .dark):
            return defaultColor(.windowBackground, .dark)
        case (.codeBlockBackground, .light):
            // --code-bg in the editor stylesheet: #f5f5f7 / #2A2828.
            return NSColor(srgbRed: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)
        case (.codeBlockBackground, .dark):
            return NSColor(srgbRed: 42 / 255, green: 40 / 255, blue: 40 / 255, alpha: 1)
        case (.textColor, .light):
            // --text in the editor stylesheet: #000 / #f5f5f7.
            return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case (.textColor, .dark):
            return NSColor(srgbRed: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)
        case (.linkColor, .light):
            // --link in the editor stylesheet: #0066cc / #2997ff.
            return NSColor(srgbRed: 0, green: 102 / 255, blue: 204 / 255, alpha: 1)
        case (.linkColor, .dark):
            return NSColor(srgbRed: 41 / 255, green: 151 / 255, blue: 255 / 255, alpha: 1)
        }
    }

    // MARK: - Rendered-surface overrides

    var editorOverrideCSS: String {
        ThemeColorScheme.allCases.compactMap { scheme in
            let slots: [(ThemeColorSlot, String)] = [
                (.codeBlockBackground, "--code-bg"), (.textColor, "--text"), (.linkColor, "--link"),
                (.editorBackground, "--mdp-editor-bg"), (.windowBackground, "--mdp-page-bg"),
            ]
            let declarations = slots.compactMap { slot, variable in
                Self.sanitizedHexColor(hexValue(slot, scheme)).map { "\(variable): \($0);" }
            }
            guard !declarations.isEmpty else { return nil }
            return ":root[data-mdp-color-scheme=\"\(scheme.rawValue)\"] { \(declarations.joined(separator: " ")) }"
        }.joined(separator: "\n")
    }

    private static func sanitizedHexColor(_ value: String?) -> String? {
        guard let value,
              value.range(of: "^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$", options: .regularExpression) != nil else { return nil }
        return value
    }

    // MARK: - Hex conversion

    static func hexString(from color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        let red = Int((srgb.redComponent * 255).rounded())
        let green = Int((srgb.greenComponent * 255).rounded())
        let blue = Int((srgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    static func color(fromHex hex: String) -> NSColor? {
        guard let sanitized = Self.sanitizedHexColor(hex) else { return nil }
        let digits = String(sanitized.dropFirst())
        var value: UInt64 = 0
        guard Scanner(string: digits).scanHexInt64(&value) else { return nil }
        // #RRGGBBAA carries alpha in the low byte (CSS order).
        let alpha: CGFloat
        if digits.count == 8 {
            alpha = CGFloat(value & 0xFF) / 255
            value >>= 8
        } else {
            alpha = 1
        }
        return NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }
}
