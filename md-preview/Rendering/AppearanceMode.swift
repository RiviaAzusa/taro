import Foundation

nonisolated enum AppearanceMode: String, CaseIterable, Codable, Sendable {
    case automatic
    case light
    case dark

    static let defaultsKey = "MarkdownPreview.appearance"
    static let defaultMode: Self = .automatic

    static var current: Self {
        get { read(from: .standard) }
        set { write(newValue, to: .standard) }
    }

    static func read(from defaults: UserDefaults?) -> Self {
        guard let rawValue = defaults?.string(forKey: defaultsKey),
              let mode = Self(rawValue: rawValue) else { return defaultMode }
        return mode
    }

    static func write(_ mode: Self, to defaults: UserDefaults?) {
        defaults?.set(mode.rawValue, forKey: defaultsKey)
    }
}
