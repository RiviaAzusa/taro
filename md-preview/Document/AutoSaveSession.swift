nonisolated enum EditorCommitOutcome: Equatable {
    case saved
    case recoveryCopyExported
    case deferredForComposition
    case failed

    var reportsAutoSaveFailure: Bool { self == .failed }
}

nonisolated struct AutoSaveSession {
    static func shouldSaveOnNavigation(enabled: Bool, hasFile: Bool, recovering: Bool) -> Bool {
        enabled && hasFile && !recovering
    }

    private var waitingForComposition = false

    mutating func deferIfComposing(_ isComposing: Bool) -> Bool {
        if isComposing { waitingForComposition = true }
        return isComposing
    }

    mutating func compositionDidEnd() -> Bool {
        let shouldResume = waitingForComposition
        waitingForComposition = false
        return shouldResume
    }
}
