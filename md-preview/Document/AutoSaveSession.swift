nonisolated enum EditorCommitOutcome: Equatable {
    case saved
    case recoveryCopyExported
    case deferredForComposition
    case failed

    var reportsAutoSaveFailure: Bool { self == .failed }
}

nonisolated struct AutoSaveSession {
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
