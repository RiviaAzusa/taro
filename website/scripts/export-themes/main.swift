import Foundation

struct Theme: Encodable {
    let id: String
    let scheme: String
    let page: String
    let code: String
    let text: String
    let accent: String
    let glass: Double?
    let themeCSS: String
    let layoutCSS: String
}

func export(_ preset: ThemePreset, _ scheme: ThemeColorScheme) -> Theme {
    let palette = scheme == .dark ? (preset.darkPalette ?? preset.palette) : preset.palette
    return Theme(
        id: preset.id.lowercased(),
        scheme: scheme.rawValue,
        page: palette.pageBackground,
        code: palette.codeBackground,
        text: palette.text,
        accent: palette.accent,
        glass: preset.surface.style == .glass ? preset.surface.glassOpacity : nil,
        themeCSS: preset.editorCSS(colors: preset.setting, surface: preset.surface,
                                   font: preset.font, reduceTransparency: false),
        layoutCSS: preset.layout.editorCSS(font: preset.font, alignment: .automatic, fullWidth: false)
    )
}

let themes = ThemePreset.standardPresets.flatMap { preset -> [Theme] in
    switch preset.flavor {
    case .light: [export(preset, .light)]
    case .dark: [export(preset, .dark)]
    case .system: [export(preset, .light), export(preset, .dark)]
    }
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
print(String(decoding: try encoder.encode(themes), as: UTF8.self))
