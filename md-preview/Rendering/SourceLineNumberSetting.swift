import Foundation

enum SourceLineNumberSetting {
    static let defaultsKey = "MarkdownPreview.showSourceLineNumbers"
    /// Line numbers are on from a fresh install; only turning them off is
    /// stored, so an untouched preference leaves no trace.
    static let defaultVisible = true

    static var current: Bool {
        get { read(from: .standard) }
        set { write(newValue, to: .standard) }
    }

    static func read(from defaults: UserDefaults?) -> Bool {
        defaults?.object(forKey: defaultsKey) as? Bool ?? defaultVisible
    }

    static func write(_ isVisible: Bool, to defaults: UserDefaults?) {
        if isVisible {
            defaults?.removeObject(forKey: defaultsKey)
        } else {
            defaults?.set(false, forKey: defaultsKey)
        }
    }
}
