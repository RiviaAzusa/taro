import Foundation

/// The click on the toolbar mode button walks the modes in this order.
/// `EditorMode` declares them in that order, so there is no second list to
/// keep in sync.
nonisolated enum EditorModeCycle {
    static var order: [EditorMode] { EditorMode.allCases }

    static func togglingSource(from mode: EditorMode, returningTo entry: EditorMode) -> EditorMode {
        mode == .source ? entry : .source
    }

    static func next(after mode: EditorMode) -> EditorMode {
        let modes = order
        guard let index = modes.firstIndex(of: mode) else { return modes[0] }
        return modes[(index + 1) % modes.count]
    }
}
