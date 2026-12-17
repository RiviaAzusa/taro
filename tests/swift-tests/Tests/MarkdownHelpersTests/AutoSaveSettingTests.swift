import Foundation
import XCTest
@testable import MarkdownHelpers

final class AutoSaveSettingTests: XCTestCase {
    func testMissingValueUsesInstantDefault() throws {
        let defaults = try makeDefaults()
        let minutes = AutoSaveSetting.currentMinutes(from: defaults)

        XCTAssertEqual(minutes, AutoSaveSetting.instant)
        XCTAssertEqual(AutoSaveSetting.interval(for: minutes), 2)
        XCTAssertNil(defaults.object(forKey: AutoSaveSetting.defaultsKey))
    }

    func testExplicitNeverIsPreserved() throws {
        let defaults = try makeDefaults()
        defaults.set(0, forKey: AutoSaveSetting.defaultsKey)
        let minutes = AutoSaveSetting.currentMinutes(from: defaults)

        XCTAssertEqual(minutes, AutoSaveSetting.disabledMinutes)
        XCTAssertNil(AutoSaveSetting.interval(for: minutes))
    }

    func testStoredValueIsClampedToSupportedRange() throws {
        let defaults = try makeDefaults()

        defaults.set(AutoSaveSetting.instant, forKey: AutoSaveSetting.defaultsKey)
        XCTAssertEqual(AutoSaveSetting.currentMinutes(from: defaults), AutoSaveSetting.instant)

        defaults.set(120, forKey: AutoSaveSetting.defaultsKey)
        XCTAssertEqual(AutoSaveSetting.currentMinutes(from: defaults), 60)
    }

    func testStoreNormalizesValueBeforePersisting() throws {
        let defaults = try makeDefaults()

        AutoSaveSetting.store(minutes: 0, in: defaults)
        XCTAssertEqual(
            defaults.integer(forKey: AutoSaveSetting.defaultsKey),
            AutoSaveSetting.disabledMinutes
        )

        AutoSaveSetting.store(minutes: AutoSaveSetting.instant, in: defaults)
        XCTAssertEqual(AutoSaveSetting.currentMinutes(from: defaults), AutoSaveSetting.instant)

        AutoSaveSetting.store(minutes: 12, in: defaults)
        XCTAssertEqual(AutoSaveSetting.currentMinutes(from: defaults), 12)
    }

    func testInstantUsesTwoSecondDelay() throws {
        XCTAssertEqual(AutoSaveSetting.interval(for: AutoSaveSetting.instant), 2)
        XCTAssertNil(AutoSaveSetting.interval(for: AutoSaveSetting.disabledMinutes))
    }

    func testEveryMenuValueSurvivesClamping() throws {
        let defaults = try makeDefaults()

        for minutes in AutoSaveSetting.menuValues {
            AutoSaveSetting.store(minutes: minutes, in: defaults)
            XCTAssertEqual(AutoSaveSetting.currentMinutes(from: defaults), minutes)
        }
    }

    func testTitleCoversEveryMenuValue() {
        let titles = AutoSaveSetting.menuValues.map(AutoSaveSetting.title(for:))
        XCTAssertTrue(titles.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    func testThirtySecondIntervalUsesDedicatedValue() throws {
        let defaults = try makeDefaults()

        defaults.set(AutoSaveSetting.thirtySeconds, forKey: AutoSaveSetting.defaultsKey)

        XCTAssertEqual(
            AutoSaveSetting.currentMinutes(from: defaults),
            AutoSaveSetting.thirtySeconds
        )
        XCTAssertEqual(AutoSaveSetting.interval(for: AutoSaveSetting.thirtySeconds), 30)
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "AutoSaveSettingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}
