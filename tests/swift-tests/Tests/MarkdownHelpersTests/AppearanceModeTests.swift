import Foundation
import XCTest
@testable import MarkdownHelpers

final class AppearanceModeTests: XCTestCase {
    func testMissingAndInvalidValuesDefaultToAutomatic() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AppearanceMode.read(from: defaults), .automatic)

        defaults.set("sepia", forKey: AppearanceMode.defaultsKey)
        XCTAssertEqual(AppearanceMode.read(from: defaults), .automatic)
        XCTAssertEqual(AppearanceMode.read(from: nil), .automatic)
    }

    func testEveryModeRoundTripsThroughDefaults() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        for mode in AppearanceMode.allCases {
            AppearanceMode.write(mode, to: defaults)
            XCTAssertEqual(AppearanceMode.read(from: defaults), mode)
        }

        AppearanceMode.write(.automatic, to: defaults)
        XCTAssertEqual(defaults.string(forKey: AppearanceMode.defaultsKey), "automatic")
    }

    func testFreshInstallStartsAutomaticWithOriginalColors() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AppearanceMode.read(from: defaults), .automatic)
        XCTAssertEqual(ThemeColorsSetting.read(from: defaults), ThemePreset.defaultPreset.setting)
        XCTAssertFalse(ThemeColorsSetting.read(from: defaults).isCustomized)
    }

    func testAppearanceChangesDoNotResetSavedThemeColors() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var colors = ThemeColorsSetting()
        colors.setHex("#123456", .windowBackground, .dark)
        colors.setHex("#FEDCBA", .textColor, .light)
        ThemeColorsSetting.write(colors, to: defaults)
        for mode in AppearanceMode.allCases {
            AppearanceMode.write(mode, to: defaults)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            XCTAssertEqual(ThemeColorsSetting.read(from: reopened), colors)
        }
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "dev.azusa.taro.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
}
