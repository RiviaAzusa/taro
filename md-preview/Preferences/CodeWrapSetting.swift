import Foundation

nonisolated enum CodeWrapSetting {
    static let defaultsKey = "MarkdownPreview.wrapCodeBlocksByDefault"

    static func read(from defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    static func write(_ enabled: Bool, to defaults: UserDefaults) {
        if enabled {
            defaults.set(true, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }
}
