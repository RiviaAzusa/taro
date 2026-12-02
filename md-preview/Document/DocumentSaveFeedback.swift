import Foundation

nonisolated struct DocumentSaveFeedback {
    enum AutoSaveFeedback {
        case none
        case failed
    }

    var autoSaveFeedback = AutoSaveFeedback.none
    private(set) var lastSavedAt: Date?

    mutating func recordSave(at date: Date = Date()) {
        lastSavedAt = date
        autoSaveFeedback = .none
    }

    mutating func reset() {
        self = Self()
    }

    func subtitle(isPending: Bool, isDirty: Bool, isAutoSaveEnabled: Bool,
                  timeZone: TimeZone = .autoupdatingCurrent) -> String {
        if autoSaveFeedback == .failed {
            return NSLocalizedString(
                "Auto-save failed", comment: "Window subtitle after an automatic save failure")
        }
        if isPending {
            return NSLocalizedString(
                "Not saved yet", comment: "Window subtitle for a new document not yet written to disk")
        }
        if isDirty {
            if isAutoSaveEnabled {
                return NSLocalizedString("Edited", comment: "Window subtitle for unsaved changes")
            }
            return NSLocalizedString(
                "Edited · Auto-save off", comment: "Window subtitle for unsaved changes while automatic saving is off")
        }
        guard let lastSavedAt else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return String(format: NSLocalizedString("Last saved %@", comment: "Window subtitle after saving"),
                      formatter.string(from: lastSavedAt))
    }
}
