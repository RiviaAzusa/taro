import XCTest

@testable import MarkdownHelpers

final class EditorProcessRestartBudgetTests: XCTestCase {
    func testFourthTerminationStopsRecoveryUntilTheDocumentChanges() {
        let start = ContinuousClock.now
        var budget = EditorProcessRestartBudget()
        for offset in 0..<3 {
            XCTAssertTrue(budget.allowRestart(at: start + .seconds(offset)))
        }
        XCTAssertFalse(budget.allowRestart(at: start + .seconds(3)))
        XCTAssertTrue(budget.isExhausted)
        XCTAssertFalse(budget.allowRestart(at: start + .seconds(60)))

        budget = EditorProcessRestartBudget()
        XCTAssertFalse(budget.isExhausted)
        XCTAssertTrue(budget.allowRestart(at: start + .seconds(60)))
    }

    func testRollingWindowLetsAnOldRestartExpireAtThirtySeconds() {
        let start = ContinuousClock.now
        var budget = EditorProcessRestartBudget()
        XCTAssertTrue(budget.allowRestart(at: start))
        XCTAssertTrue(budget.allowRestart(at: start + .seconds(10)))
        XCTAssertTrue(budget.allowRestart(at: start + .seconds(20)))
        XCTAssertTrue(budget.allowRestart(at: start + .seconds(30)))
        XCTAssertFalse(budget.allowRestart(at: start + .seconds(39)))
    }
}
