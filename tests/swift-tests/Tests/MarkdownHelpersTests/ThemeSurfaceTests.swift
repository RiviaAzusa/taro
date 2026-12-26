import AppKit
import XCTest
@testable import MarkdownHelpers

final class ThemeSurfaceTests: XCTestCase {
    func testDefaultSurfaceRemovesAllStoredKeys() throws {
        let suite = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let custom = ThemeSurfaceSetting(style: .glass, glassOpacity: 0.42)
        ThemeSurfaceSetting.write(custom, to: defaults)
        XCTAssertEqual(ThemeSurfaceSetting.read(from: defaults), custom)

        ThemeSurfaceSetting.write(ThemeSurfaceSetting(), to: defaults)
        XCTAssertEqual(ThemeSurfaceSetting.read(from: defaults), ThemeSurfaceSetting())
        XCTAssertTrue(ThemeSurfaceSetting.read(from: defaults).isDefault)
    }

    func testSavedLookDecodesLegacyPayloadsWithoutSurface() throws {
        let current = ThemePreset.SavedLook(
            colors: ThemeColorsSetting(),
            font: .system,
            layout: ReaderLayoutSetting(),
            appearance: .automatic,
            surface: ThemeSurfaceSetting(style: .glass, glassOpacity: 0.4)
        )
        let encoded = try JSONEncoder().encode(current)
        var jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        jsonObject.removeValue(forKey: "surface")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decoded = try JSONDecoder().decode(ThemePreset.SavedLook.self, from: legacyData)
        XCTAssertEqual(decoded.surface, ThemeSurfaceSetting())
        XCTAssertEqual(decoded.colors, current.colors)
        XCTAssertEqual(decoded.font, current.font)
        XCTAssertEqual(decoded.appearance, current.appearance)
    }

    func testGlassCSSHonorsReduceTransparency() {
        let frost = ThemePreset.builtIn.first { $0.name == "Frost" }!
        let smoke = ThemePreset.builtIn.first { $0.name == "Smoke" }!
        XCTAssertEqual(ThemePreset.builtIn.filter { $0.surface.usesGlassBackdrop }.count, 2)
        XCTAssertTrue(frost.surface.usesGlassBackdrop)
        XCTAssertTrue(smoke.surface.usesGlassBackdrop)

        let liveCSS = frost.surface.combinedEditorCSS(colors: frost.setting, reduceTransparency: false)
        XCTAssertTrue(liveCSS.contains("background: transparent !important;"))

        let reducedCSS = frost.surface.combinedEditorCSS(colors: frost.setting, reduceTransparency: true)
        XCTAssertEqual(reducedCSS, frost.setting.editorOverrideCSS)
        XCTAssertFalse(reducedCSS.contains("background: transparent !important;"))
    }

    @MainActor
    func testGlassThemesCustomizeTitlebarTabBarAndBackdrop() {
        let glass = ThemeSurfaceSetting(style: .glass, glassOpacity: 0.5)
        XCTAssertTrue(DocumentTitlebarTheme.usesWindowBackground(
            colors: ThemeColorsSetting(), scheme: .dark, isFullScreen: false, surface: glass))
        XCTAssertFalse(DocumentTitlebarTheme.usesWindowBackground(
            colors: ThemeColorsSetting(), scheme: .dark, isFullScreen: true, surface: glass))

        let tabTint = DocumentTabBarTheme.capsuleTint(colors: ThemeColorsSetting(), scheme: .dark, surface: glass)
        XCTAssertLessThan(tabTint.alphaComponent, 0.5)

        let backdrop = DocumentBackdropView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        backdrop.apply(surface: ThemeSurfaceSetting(), colors: ThemeColorsSetting(), isFullScreen: false)
        XCTAssertTrue(backdrop.isHidden)

        backdrop.apply(surface: glass, colors: ThemeColorsSetting(), isFullScreen: false)
        XCTAssertFalse(backdrop.isHidden)

        backdrop.apply(surface: glass, colors: ThemeColorsSetting(), isFullScreen: true)
        XCTAssertFalse(backdrop.isHidden)
    }
}
