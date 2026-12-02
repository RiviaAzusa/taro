import Foundation

nonisolated struct EditorProcessRestartBudget {
    private static let window: Duration = .seconds(30)
    private static let maximumRestarts = 3

    private var restarts: [ContinuousClock.Instant] = []
    private(set) var isExhausted = false

    mutating func allowRestart(at now: ContinuousClock.Instant = .now) -> Bool {
        guard !isExhausted else { return false }
        restarts.removeAll { $0.duration(to: now) >= Self.window }
        guard restarts.count < Self.maximumRestarts else {
            isExhausted = true
            return false
        }
        restarts.append(now)
        return true
    }
}
