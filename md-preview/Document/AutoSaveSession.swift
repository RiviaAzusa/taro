nonisolated enum EditorCommitOutcome: Equatable {
    case saved
    case deferredForComposition
    case failed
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

    mutating func shouldReportFailure(_ outcome: EditorCommitOutcome, isComposing: Bool) -> Bool {
        // The native composition state may already have changed by the time the snapshot returns.
        if outcome == .deferredForComposition { _ = deferIfComposing(isComposing) }
        return outcome == .failed
    }
}
