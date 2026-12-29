import Foundation
import XCTest
@testable import MarkdownHelpers

final class ThemePresetTests: XCTestCase {
    func testOriginalDarkBackgroundMatchesRequestedRGB() {
        XCTAssertEqual(ThemeColorsSetting.hexString(from: ThemeColorsSetting.defaultColor(.windowBackground, .dark)), "#1C1C1C")
        XCTAssertEqual(ThemePreset.defaultPreset.darkPalette?.pageBackground, "#1C1C1C")
        XCTAssertEqual(ThemeColorsSetting.hexString(from: ThemeColorsSetting.defaultColor(.codeBlockBackground, .light)),
                       ThemePreset.defaultPreset.palette.codeBackground)
        XCTAssertEqual(ThemeColorsSetting.hexString(from: ThemeColorsSetting.defaultColor(.codeBlockBackground, .dark)),
                       ThemePreset.defaultPreset.darkPalette?.codeBackground)
        XCTAssertEqual(ThemeColorsSetting.hexString(from: ThemeColorsSetting.defaultColor(.linkColor, .light)),
                       ThemePreset.defaultPreset.palette.accent)
        XCTAssertEqual(ThemeColorsSetting.hexString(from: ThemeColorsSetting.defaultColor(.linkColor, .dark)),
                       ThemePreset.defaultPreset.darkPalette?.accent)
        XCTAssertFalse(ThemePreset.defaultPreset.setting.isCustomized)
    }

    func testFixedPresetsLockTheirAppearanceAndSystemPresetsRemainAdjustable() {
        let light = Set(["Paper", "Editorial", "Frost"])
        let dark = Set(["Graphite", "Smoke"])
        for preset in ThemePreset.builtIn {
            let required = preset.requiredAppearance
            if light.contains(preset.name) { XCTAssertEqual(required, .light, preset.name) }
            else if dark.contains(preset.name) { XCTAssertEqual(required, .dark, preset.name) }
            else { XCTAssertTrue(["Original", "Taro"].contains(preset.name)); XCTAssertNil(required) }
        }
    }

    func testPresetNamesAreUsableWithoutATranslation() {
        // The gallery card and the View ▸ Themes item both name a preset this
        // way, in the same order, so the two never disagree about a theme.
        XCTAssertEqual(ThemePreset.builtIn.map(\.id).count, Set(ThemePreset.builtIn.map(\.id)).count)
        XCTAssertEqual(ThemePreset.builtIn.first, .defaultPreset)
        for preset in ThemePreset.builtIn {
            XCTAssertFalse(preset.localizedName.hasPrefix("theme_"), preset.name)
            XCTAssertFalse(preset.localizedName.isEmpty)
        }
    }

    func testThemeIdentityDoesNotDependOnCustomColors() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let graphite = try XCTUnwrap(ThemePreset.builtIn.first { $0.name == "Graphite" })
        ThemeColorsSetting.write(graphite.setting, to: defaults)
        XCTAssertEqual(ThemePreset.applied(in: defaults), .defaultPreset)
        XCTAssertNil(ThemePreset.applied(in: defaults).requiredAppearance)
        defaults.set(graphite.id, forKey: ThemePreset.appliedPresetKey)
        ThemeColorsSetting.write(ThemeColorsSetting(), to: defaults)
        XCTAssertEqual(ThemePreset.applied(in: defaults).requiredAppearance, .dark)
    }

    func testSavedLooksSurviveSwitchingAndReopeningDefaults() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = ThemePreset.defaultPreset
        let graphite = try XCTUnwrap(ThemePreset.builtIn.first { $0.name == "Graphite" })
        var look = original.restoredLook(in: defaults)
        XCTAssertEqual(look.appearance, .automatic)
        look.appearance = .light
        look.colors = graphite.setting // A matching custom palette is still Original.
        look.layout.isCustomized = true
        look.layout.marginsPercent = 25
        look.font = try XCTUnwrap(DocumentFontSetting.allCases.last)
        original.save(look, in: defaults)
        var darkLook = graphite.restoredLook(in: defaults)
        darkLook.layout.lineSpacing = 1.8
        darkLook.appearance = .light // Fixed themes must reconcile obsolete saved values.
        graphite.save(darkLook, in: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(original.restoredLook(in: reopened), look)
        XCTAssertEqual(graphite.restoredLook(in: reopened).appearance, .dark)
        XCTAssertEqual(graphite.restoredLook(in: reopened).layout.lineSpacing, 1.8)
        let reset = ThemePreset.SavedLook(colors: original.setting, font: original.font,
                                         layout: ReaderLayoutSetting(), appearance: .automatic)
        original.save(reset, in: reopened)
        XCTAssertEqual(original.restoredLook(in: defaults), reset)
        XCTAssertEqual(graphite.restoredLook(in: defaults).layout.lineSpacing, 1.8)
    }

    func testOriginalLeavesPageBackgroundToNativeWindow() throws {
        let original = ThemePreset.defaultPreset.setting
        XCTAssertFalse(original.isCustomized)
        XCTAssertEqual(original.editorOverrideCSS, "")
        for preset in ThemePreset.builtIn where preset != .defaultPreset {
            for scheme in ThemeColorScheme.allCases {
                let background = try XCTUnwrap(preset.setting.hexValue(.windowBackground, scheme))
                XCTAssertTrue(preset.setting.editorOverrideCSS.contains("--mdp-page-bg: \(background)"))
            }
        }
    }

    func testOriginalClearsEveryStoredColorOverride() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var customized = ThemeColorsSetting()
        for scheme in ThemeColorScheme.allCases {
            for slot in ThemeColorSlot.allCases {
                customized.setHex("#123456", slot, scheme)
            }
        }
        ThemeColorsSetting.write(customized, to: defaults)
        ThemeColorsSetting.write(ThemePreset.defaultPreset.setting, to: defaults)

        let restored = ThemeColorsSetting.read(from: defaults)
        XCTAssertFalse(restored.isCustomized)
        XCTAssertEqual(restored.editorOverrideCSS, "")
        for scheme in ThemeColorScheme.allCases {
            XCTAssertFalse(restored.hasWindowBackgroundOverride(for: scheme))
            for slot in ThemeColorSlot.allCases {
                XCTAssertNil(defaults.object(forKey: ThemeColorsSetting.defaultsKey(scheme, slot)))
            }
        }
    }

    func testOtherPresetsKeepTheirPalettesForBothAppearances() {
        for preset in ThemePreset.builtIn where preset != .defaultPreset {
            for scheme in ThemeColorScheme.allCases {
                let palette = scheme == .dark ? (preset.darkPalette ?? preset.palette) : preset.palette
                XCTAssertEqual(preset.setting.hexValue(.windowBackground, scheme), palette.pageBackground)
                XCTAssertEqual(preset.setting.hexValue(.codeBlockBackground, scheme), palette.codeBackground)
                XCTAssertEqual(preset.setting.hexValue(.textColor, scheme), palette.text)
                XCTAssertEqual(preset.setting.hexValue(.linkColor, scheme), palette.accent)
            }
        }
    }

    func testGalleryDesignsAndPrintedStyles() {
        XCTAssertEqual(ThemePreset.builtIn.map(\.design),
                       [.original, .paper, .editorial, .graphite, .frost, .smoke, .taro])
        for preset in ThemePreset.builtIn {
            let css = preset.editorCSS(colors: preset.setting, surface: preset.surface,
                                       font: preset.font, reduceTransparency: true)
            XCTAssertFalse(css.contains("background: transparent !important"))
            if preset.design == .original {
                XCTAssertEqual(css, "")
            } else {
                XCTAssertTrue(css.contains(".tiptap blockquote"))
            }
            if preset.design == .paper || preset.design == .smoke {
                XCTAssertTrue(css.contains("Songti SC"))
                let custom = preset.editorCSS(colors: preset.setting, surface: preset.surface,
                                              font: .system, reduceTransparency: false)
                XCTAssertFalse(custom.contains("Songti SC"))
            }
        }
    }

    func testTaroFollowsTheSystemAndKeepsItsDrawingsWithACustomFont() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let taro = try XCTUnwrap(ThemePreset.builtIn.first { $0.design == .taro })
        let look = taro.restoredLook(in: defaults)
        XCTAssertEqual(look.appearance, .automatic)
        XCTAssertNotEqual(look.colors.hexValue(.windowBackground, .light),
                          look.colors.hexValue(.windowBackground, .dark))

        for font in [taro.font, .georgia] {
            let css = taro.editorCSS(colors: look.colors, surface: look.surface,
                                     font: font, reduceTransparency: false)
            XCTAssertEqual(css.contains("'Taro Round'"), font == taro.font)
            XCTAssertEqual(css.components(separatedBy: "--taro-ribbon: url(\"data:image/svg+xml,%3Csvg").count, 3)
            XCTAssertEqual(css.components(separatedBy: "--taro-dessert: url(\"data:image/svg+xml,%3Csvg").count, 3)
            XCTAssertFalse(css.contains("<svg"))
        }
    }

    func testEditorialMigrationUpdatesFactoryValuesInActiveAndSavedLooks() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let editorial = try XCTUnwrap(ThemePreset.builtIn.first { $0.design == .editorial })
        let old = ThemePreset(.editorial, flavor: .light,
                              palette: .init(pageBackground: "#FAFAF8", codeBackground: "#EEF1EF",
                                             text: "#202422", accent: "#20604F"))
        var look = ThemePreset.SavedLook(colors: old.setting, font: .iowan,
                                         layout: .init(isCustomized: true, lineSpacing: 1.72, marginsPercent: 16),
                                         appearance: .light)
        editorial.recordApplied(in: defaults)
        ThemeColorsSetting.write(look.colors, to: defaults)
        DocumentFontSetting.write(look.font, to: defaults)
        ReaderLayoutSetting.write(look.layout, to: defaults)
        look.font = .georgia
        look.colors.setHex("#774433", .linkColor, .light)
        look.layout.lineSpacing = 1.9
        editorial.save(look, in: defaults)

        ThemePreset.migrate(in: defaults)
        XCTAssertEqual(ThemeColorsSetting.read(from: defaults), editorial.setting)
        XCTAssertEqual(DocumentFontSetting.read(from: defaults), .system)
        XCTAssertEqual(ReaderLayoutSetting.read(from: defaults), editorial.layout)
        let restored = editorial.restoredLook(in: defaults)
        XCTAssertEqual(restored.colors.hexValue(.linkColor, .light), "#774433")
        XCTAssertEqual(restored.colors.hexValue(.textColor, .light), editorial.palette.text)
        XCTAssertEqual(restored.font, .georgia)
        XCTAssertEqual(restored.layout, look.layout)
        ThemePreset.migrate(in: defaults)
        XCTAssertEqual(editorial.restoredLook(in: defaults), restored)
    }

    func testReadingLookMigrationPreservesCustomizations() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let paper = try XCTUnwrap(ThemePreset.builtIn.first { $0.design == .paper })
        let previous = ThemePreset(.paper, flavor: .light,
                                   palette: .init(pageBackground: "#EEEDED", codeBackground: "#E3E1E1",
                                                  text: "#262626", accent: "#DE4A4F"))
        paper.recordApplied(in: defaults)
        ThemeColorsSetting.write(previous.setting, to: defaults)
        let customLayout = ReaderLayoutSetting(isCustomized: true, lineSpacing: 1.4)
        ReaderLayoutSetting.write(customLayout, to: defaults)
        var custom = paper.restoredLook(in: defaults)
        custom.colors.setHex("#FFFFFF", .windowBackground, .light)
        paper.save(custom, in: defaults)
        ThemePreset.migrate(in: defaults)
        XCTAssertEqual(ThemeColorsSetting.read(from: defaults), paper.setting)
        XCTAssertEqual(ReaderLayoutSetting.read(from: defaults), customLayout)
        XCTAssertEqual(paper.restoredLook(in: defaults), custom)
    }

    func testRetiredThemeRestoresDestinationWithoutOverwritingIt() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let graphite = try XCTUnwrap(ThemePreset.builtIn.first { $0.design == .graphite })
        var saved = graphite.restoredLook(in: defaults)
        saved.surface = ThemeSurfaceSetting(style: .glass, glassOpacity: 0.8)
        graphite.save(saved, in: defaults)
        defaults.set("Dusk", forKey: ThemePreset.appliedPresetKey)
        ThemePreset.migrate(in: defaults)
        XCTAssertEqual(ThemePreset.applied(in: defaults), graphite)
        XCTAssertEqual(ThemeSurfaceSetting.read(from: defaults), saved.surface)
        XCTAssertEqual(graphite.restoredLook(in: defaults), saved)
        XCTAssertNotNil(defaults.data(forKey: "MarkdownPreview.theme.savedLook.v1.Dusk"))
    }
}
