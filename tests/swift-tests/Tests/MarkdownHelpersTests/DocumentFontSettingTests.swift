import Foundation
import XCTest
@testable import MarkdownHelpers

final class DocumentFontSettingTests: XCTestCase {
    func testMissingAndInvalidValuesFallBackToTheSystemFace() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(DocumentFontSetting.read(from: defaults), .system)
        XCTAssertEqual(DocumentFontSetting.read(from: nil), .system)

        defaults.set("comic-sans", forKey: DocumentFontSetting.defaultsKey)
        XCTAssertEqual(DocumentFontSetting.read(from: defaults), .system)
    }

    // The pre-list "Serif" option was the New York stack. A reader who chose
    // it keeps the same face across the rename rather than snapping back to
    // the system one.
    func testTheLegacySerifValueMigratesToNewYork() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("serif", forKey: DocumentFontSetting.defaultsKey)
        XCTAssertEqual(DocumentFontSetting.read(from: defaults), .newYork)
    }

    func testEveryFaceRoundTripsAndTheDefaultClearsItsKey() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        for setting in DocumentFontSetting.allCases {
            DocumentFontSetting.write(setting, to: defaults)
            XCTAssertEqual(DocumentFontSetting.read(from: defaults), setting)
        }

        DocumentFontSetting.write(.system, to: defaults)
        XCTAssertNil(defaults.object(forKey: DocumentFontSetting.defaultsKey))
    }

    // Every stack has to end in a generic family, or macOS's per-script cascade
    // has nothing to fall back to for text the named faces don't cover — the
    // zh-Hans localisation being the case that would break first.
    func testEveryStackEndsInAGenericFamily() {
        let generics = ["serif", "sans-serif", "monospace"]
        for setting in DocumentFontSetting.allCases {
            let last = setting.fontFamily
                .split(separator: ",")
                .last
                .map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertNotNil(last, "\(setting) has no font stack")
            XCTAssertTrue(generics.contains(last ?? ""),
                          "\(setting) ends in \(last ?? "nothing"), not a generic family")
        }
    }

    func testCodeSizeIsCorrectedPerFace() {
        XCTAssertEqual(DocumentFontSetting.system.codeFontSize, "0.9em")
        XCTAssertEqual(DocumentFontSetting.rounded.codeFontSize, "0.9em")
        XCTAssertEqual(DocumentFontSetting.monospace.codeFontSize, "1em")
        for setting in DocumentFontSetting.allCases where setting.isSerif {
            XCTAssertNotEqual(setting.codeFontSize,
                              DocumentFontSetting.system.codeFontSize,
                              "\(setting) reuses the sans correction")
        }
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "doc.md-preview.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
}
