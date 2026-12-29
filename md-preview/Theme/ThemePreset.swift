//
//  ThemePreset.swift
//  md-preview
//
//  Named built-in theme presets. Each theme remembers its customized look.
//  First selection uses the built-in defaults; Reset restores those defaults.
//  Applying a fixed preset also locks the app's appearance to the preset's
//  flavor so the native chrome (sidebar, toolbar) matches. Original and Taro
//  remember their adjustable appearance and carry a separate dark palette, so
//  both schemes stay readable while the app keeps tracking the system look.
//

import Foundation

nonisolated struct ThemePreset: Identifiable, Equatable, Sendable {

    enum Design: String, Sendable {
        case original = "Original"
        case paper = "Paper"
        case editorial = "Editorial"
        case graphite = "Graphite"
        case frost = "Frost"
        case smoke = "Smoke"
        case taro = "Taro"
    }

    /// One scheme's colors ("#RRGGBB" each).
    struct Palette: Equatable, Sendable {
        /// Page background — window, gutters, and (via fallback) the
        /// editor page. For glass themes, this is the neutral tint color.
        let pageBackground: String
        /// Code block background.
        let codeBackground: String
        /// Body text.
        let text: String
        /// Accent — the link color, and the card sample's highlight.
        let accent: String
    }

    /// What applying the preset does to the app appearance: pin light,
    /// pin dark, or keep Automatic (`.system`).
    enum Flavor: Sendable {
        case light
        case dark
        case system
    }

    /// Display name; localization key is "theme_\(name)".
    var name: String { design.rawValue }
    let design: Design
    let flavor: Flavor
    /// The reading face the preset applies. A preset is a whole reading
    /// look, not only a palette — Books' themes carry a typeface too, and
    /// the gallery card draws its "Aa" in this face so the cards differ the
    /// way the pages will.
    let font: DocumentFontSetting
    /// The palette; for a `.system` preset, the light-scheme palette.
    let palette: Palette
    /// Dark-scheme palette for `.system` presets. Nil reuses `palette`,
    /// which is right for presets that pin their flavor.
    let darkPalette: Palette?
    /// Native window surface material (`.solid` or `.glass`).
    let surface: ThemeSurfaceSetting
    /// The preset expanded into slot values for both schemes. Precomputed:
    /// the settings pane compares the stored colors against it on every
    /// update, and expansion sanitizes each value through a regex.
    let setting: ThemeColorsSetting

    init(_ design: Design, flavor: Flavor,
         palette: Palette, darkPalette: Palette? = nil,
         font: DocumentFontSetting = .system,
         surface: ThemeSurfaceSetting = ThemeSurfaceSetting(),
         usesDefaultColors: Bool = false) {
        self.design = design
        self.flavor = flavor
        self.font = font
        self.palette = palette
        self.darkPalette = darkPalette
        self.surface = surface
        if usesDefaultColors {
            self.setting = ThemeColorsSetting()
            return
        }
        var setting = ThemeColorsSetting()
        for scheme in ThemeColorScheme.allCases {
            let colors = scheme == .dark ? (darkPalette ?? palette) : palette
            setting.setHex(colors.pageBackground, .windowBackground, scheme)
            setting.setHex(colors.codeBackground, .codeBlockBackground, scheme)
            setting.setHex(colors.text, .textColor, scheme)
            setting.setHex(colors.accent, .linkColor, scheme)
        }
        self.setting = setting
    }

    var id: String { name }

    /// What the gallery card and the View ▸ Themes item call this theme. A
    /// preset added without a translation still gets a readable name.
    var localizedName: String {
        let key = "theme_\(name)"
        let localized = NSLocalizedString(key, comment: "Theme name")
        return localized == key ? name : localized
    }

    /// Fixed palettes must keep matching native chrome. `.system` presets follow
    /// the user's appearance choice. Editing colors never changes theme identity.
    var requiredAppearance: AppearanceMode? {
        switch flavor {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    static let appliedPresetKey = "MarkdownPreview.theme.appliedPreset"

    func recordApplied(in defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: Self.appliedPresetKey)
    }

    /// Identity is explicit: custom colors never select a preset by coincidence.
    /// Older installs with no gallery selection belong to Original.
    static func applied(in defaults: UserDefaults = .standard) -> ThemePreset {
        builtIn.first { $0.id == defaults.string(forKey: appliedPresetKey) } ?? defaultPreset
    }

    struct SavedLook: Codable, Equatable {
        var colors: ThemeColorsSetting
        var font: DocumentFontSetting
        var layout: ReaderLayoutSetting
        var appearance: AppearanceMode
        var surface: ThemeSurfaceSetting

        init(colors: ThemeColorsSetting,
             font: DocumentFontSetting,
             layout: ReaderLayoutSetting,
             appearance: AppearanceMode,
             surface: ThemeSurfaceSetting = ThemeSurfaceSetting()) {
            self.colors = colors
            self.font = font
            self.layout = layout
            self.appearance = appearance
            self.surface = surface
        }

        enum CodingKeys: String, CodingKey {
            case colors, font, layout, appearance, surface
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            colors = try container.decode(ThemeColorsSetting.self, forKey: .colors)
            font = try container.decode(DocumentFontSetting.self, forKey: .font)
            layout = try container.decode(ReaderLayoutSetting.self, forKey: .layout)
            appearance = try container.decode(AppearanceMode.self, forKey: .appearance)
            surface = try container.decodeIfPresent(ThemeSurfaceSetting.self, forKey: .surface)
                ?? ThemeSurfaceSetting()
        }
    }

    private static func savedLookKey(_ id: String) -> String { "MarkdownPreview.theme.savedLook.v1.\(id)" }

    static func migrate(in defaults: UserDefaults) {
        let migration = "MarkdownPreview.theme.readingRhythm.v1"
        guard !defaults.bool(forKey: migration) else { return }
        defer { defaults.set(true, forKey: migration) }

        let oldGlass = savedLookKey("Obsidian")
        let smoke = savedLookKey(Design.smoke.rawValue)
        if let data = defaults.data(forKey: oldGlass), defaults.data(forKey: smoke) == nil {
            defaults.set(data, forKey: smoke)
        }
        if defaults.string(forKey: appliedPresetKey) == "Obsidian" {
            defaults.set(Design.smoke.rawValue, forKey: appliedPresetKey)
        }
        for preset in builtIn {
            preset.updateFactoryLook(in: defaults)
        }
        guard let id = defaults.string(forKey: appliedPresetKey) else { return }
        let design: Design
        switch id {
        case "Calm", "Focus": design = .paper
        case "Quiet", "Dusk", "Midnight": design = .graphite
        case "Bold": design = .original
        default: return
        }
        guard let preset = builtIn.first(where: { $0.design == design }) else { return }
        let outgoing = SavedLook(colors: .read(from: defaults), font: .read(from: defaults),
                                 layout: .read(from: defaults), appearance: .read(from: defaults),
                                 surface: .read(from: defaults))
        if let data = try? JSONEncoder().encode(outgoing) {
            defaults.set(data, forKey: savedLookKey(id))
        }
        let look = preset.restoredLook(in: defaults)
        ThemeColorsSetting.write(look.colors, to: defaults)
        ThemeSurfaceSetting.write(look.surface, to: defaults)
        DocumentFontSetting.write(look.font, to: defaults)
        ReaderLayoutSetting.write(look.layout, to: defaults)
        AppearanceMode.write(look.appearance, to: defaults)
        preset.recordApplied(in: defaults)
    }

    private func updateFactoryLook(in defaults: UserDefaults) {
        let palettes: [Palette]
        let oldLayout: ReaderLayoutSetting
        let oldFont: DocumentFontSetting
        switch design {
        case .original, .taro: return
        case .paper:
            palettes = [.init(pageBackground: "#EEEDED", codeBackground: "#E3E1E1", text: "#262626", accent: "#DE4A4F")]
            oldLayout = .init(isCustomized: true, lineSpacing: 1.85, characterSpacingPercent: 2, marginsPercent: 44)
            oldFont = .charter
        case .editorial:
            palettes = [.init(pageBackground: "#FAFAF8", codeBackground: "#EEF1EF", text: "#202422", accent: "#20604F")]
            oldLayout = .init(isCustomized: true, lineSpacing: 1.72, marginsPercent: 16)
            oldFont = .iowan
        case .graphite:
            palettes = [
                .init(pageBackground: "#1D1E1F", codeBackground: "#2E2F30", text: "#E0E1E0", accent: "#42A2E6"),
                .init(pageBackground: "#1D1E1F", codeBackground: "#2A2C2E", text: "#E0E1E0", accent: "#88B9EC")
            ]
            oldLayout = .init()
            oldFont = .system
        case .frost:
            palettes = [.init(pageBackground: "#FFFFFF", codeBackground: "#EFF3FA", text: "#141416", accent: "#005CBF")]
            oldLayout = .init()
            oldFont = .system
        case .smoke:
            palettes = [
                .init(pageBackground: "#141416", codeBackground: "#2B2B2F", text: "#EFEFF2", accent: "#86C2FF"),
                .init(pageBackground: "#141416", codeBackground: "#2B2B2F", text: "#EFEFF2", accent: "#58A6FF")
            ]
            oldLayout = .init()
            oldFont = .system
        }

        let previous = palettes.map { ThemePreset(design, flavor: flavor, palette: $0).setting }
        func updated(_ look: SavedLook) -> SavedLook {
            var next = look
            for scheme in ThemeColorScheme.allCases {
                for slot in ThemeColorSlot.allCases {
                    let color = look.colors.hexValue(slot, scheme)
                    if previous.contains(where: { $0.hexValue(slot, scheme) == color }) {
                        next.colors.setHex(setting.hexValue(slot, scheme), slot, scheme)
                    }
                }
            }
            let firstPaper = design == .paper && previous.contains(look.colors) && look.layout == ReaderLayoutSetting()
            if look.layout == oldLayout || firstPaper {
                next.layout = layout
            }
            if look.font == oldFont { next.font = font }
            return next
        }

        if defaults.string(forKey: Self.appliedPresetKey) == id {
            let active = SavedLook(colors: .read(from: defaults), font: .read(from: defaults),
                                   layout: .read(from: defaults), appearance: .read(from: defaults),
                                   surface: .read(from: defaults))
            let next = updated(active)
            ThemeColorsSetting.write(next.colors, to: defaults)
            ReaderLayoutSetting.write(next.layout, to: defaults)
            DocumentFontSetting.write(next.font, to: defaults)
        }
        if defaults.data(forKey: Self.savedLookKey(id)) != nil {
            save(updated(restoredLook(in: defaults)), in: defaults)
        }
    }

    func save(_ look: SavedLook, in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(look) else { return }
        defaults.set(data, forKey: Self.savedLookKey(id))
    }

    func restoredLook(in defaults: UserDefaults = .standard) -> SavedLook {
        if let data = defaults.data(forKey: Self.savedLookKey(id)),
           var look = try? JSONDecoder().decode(SavedLook.self, from: data) {
            look.appearance = requiredAppearance ?? look.appearance
            return look
        }
        return SavedLook(colors: setting, font: font,
                         layout: layout,
                         appearance: requiredAppearance ?? .automatic,
                         surface: surface)
    }

    /// The default theme: Reset Colors returns to it, and it leads the gallery.
    static var defaultPreset: ThemePreset { builtIn[0] }

    var layout: ReaderLayoutSetting {
        switch design {
        case .original: .init()
        case .paper: .init(isCustomized: true, lineSpacing: 1.85, characterSpacingPercent: 2)
        case .editorial: .init(isCustomized: true, lineSpacing: 1.75)
        case .graphite: .init(isCustomized: true, lineSpacing: 1.55)
        case .frost: .init(isCustomized: true, lineSpacing: 1.75, characterSpacingPercent: 1)
        case .smoke: .init(isCustomized: true, lineSpacing: 1.85, characterSpacingPercent: 1.5)
        case .taro: .init(isCustomized: true, lineSpacing: 1.8, characterSpacingPercent: 1)
        }
    }

    static let standardPresets: [ThemePreset] = [
        ThemePreset(.original, flavor: .system,
                    palette: Palette(pageBackground: "#FFFFFF", codeBackground: "#F9F9F9",
                                     text: "#000000", accent: "#0068DA"),
                    darkPalette: Palette(pageBackground: "#1C1C1C", codeBackground: "#262626",
                                         text: "#E6E6E6", accent: "#419CFF"),
                    usesDefaultColors: true),
        ThemePreset(.paper, flavor: .light,
                    palette: Palette(pageBackground: "#F7F5EF", codeBackground: "#EEECE5",
                                     text: "#35332F", accent: "#963F36"),
                    font: .charter),
        ThemePreset(.editorial, flavor: .light,
                    palette: Palette(pageBackground: "#FAFAF9", codeBackground: "#F0F0EF",
                                     text: "#323232", accent: "#354C61")),
        ThemePreset(.graphite, flavor: .dark,
                    palette: Palette(pageBackground: "#26282C", codeBackground: "#1D1F22",
                                     text: "#DCDFE3", accent: "#A1C4E4")),
        ThemePreset(.frost, flavor: .light,
                    palette: Palette(pageBackground: "#FFFFFF", codeBackground: "#EFF3FA",
                                     text: "#24272C", accent: "#285887"),
                    surface: ThemeSurfaceSetting(style: .glass, glassOpacity: 0.56)),
        ThemePreset(.smoke, flavor: .dark,
                    palette: Palette(pageBackground: "#141416", codeBackground: "#28292D",
                                     text: "#ECEAE7", accent: "#B4CEE5"),
                    font: .iowan,
                    surface: ThemeSurfaceSetting(style: .glass, glassOpacity: 0.50)),
    ]

    static let builtIn = standardPresets + [
        ThemePreset(.taro, flavor: .system,
                    palette: Palette(pageBackground: "#FDF9F8", codeBackground: "#F6EFF7",
                                     text: "#3D2A47", accent: "#7B4FA0"),
                    darkPalette: Palette(pageBackground: "#231C29", codeBackground: "#2E2536",
                                         text: "#EDE4EC", accent: "#CDA9E2"),
                    font: .rounded),
    ]
}
