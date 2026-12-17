import Foundation
import XCTest
@testable import MarkdownHelpers

final class DefaultHandlerPromptTests: XCTestCase {
    func testHintRequiresTwoDistinctDocuments() {
        var history = DefaultHandlerPrompt.ReadingHistory()
        XCTAssertFalse(history.record(URL(fileURLWithPath: "/docs/a.md")))
        XCTAssertFalse(history.record(URL(fileURLWithPath: "/docs/./a.md")))
        XCTAssertTrue(history.record(URL(fileURLWithPath: "/docs/b.md")))
    }

    private let ownBundleID = "dev.azusa.taro"

    func testAsksWhenNeverAskedAndAnotherAppOpensMarkdown() {
        XCTAssertEqual(
            DefaultHandlerPrompt.decision(hasAsked: false,
                                          currentHandlerBundleID: "com.example.editor",
                                          ownBundleID: ownBundleID),
            .ask
        )
    }

    func testAsksWhenNoAppIsRegisteredForMarkdown() {
        XCTAssertEqual(
            DefaultHandlerPrompt.decision(hasAsked: false,
                                          currentHandlerBundleID: nil,
                                          ownBundleID: ownBundleID),
            .ask
        )
    }

    func testDoesNotAskTwiceWhateverTheReaderAnswered() throws {
        let defaults = try makeDefaults()
        XCTAssertFalse(defaults.bool(forKey: DefaultHandlerPrompt.didAskKey))

        DefaultHandlerPrompt.markAsked(in: defaults)
        XCTAssertEqual(
            DefaultHandlerPrompt.decision(hasAsked: defaults.bool(forKey: DefaultHandlerPrompt.didAskKey),
                                          currentHandlerBundleID: "com.example.editor",
                                          ownBundleID: ownBundleID),
            .skip
        )
    }

    func testBeingTheDefaultAppSettlesTheQuestion() {
        XCTAssertEqual(
            DefaultHandlerPrompt.decision(hasAsked: false,
                                          currentHandlerBundleID: ownBundleID,
                                          ownBundleID: ownBundleID),
            .skip
        )
    }

    func testIsDefaultNeedsBothIdentifiersToMatch() {
        XCTAssertTrue(DefaultHandlerPrompt.isDefault(currentHandlerBundleID: ownBundleID,
                                                     ownBundleID: ownBundleID))
        XCTAssertFalse(DefaultHandlerPrompt.isDefault(currentHandlerBundleID: "com.example.editor",
                                                      ownBundleID: ownBundleID))
        // An unknown own identifier must not make every app look like the default.
        XCTAssertFalse(DefaultHandlerPrompt.isDefault(currentHandlerBundleID: "com.example.editor",
                                                      ownBundleID: nil))
        XCTAssertFalse(DefaultHandlerPrompt.isDefault(currentHandlerBundleID: nil, ownBundleID: nil))
        XCTAssertFalse(DefaultHandlerPrompt.isDefault(currentHandlerBundleID: nil, ownBundleID: ownBundleID))
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "DefaultHandlerPromptTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}
