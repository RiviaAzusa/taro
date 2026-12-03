import Foundation

enum SourceLineNumberSetting {
    private static let defaultsKey = "MarkdownPreview.showSourceLineNumbers"

    static var current: Bool {
        get {
            UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
        }
        set {
            if newValue {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            } else {
                UserDefaults.standard.set(false, forKey: defaultsKey)
            }
        }
    }
}
