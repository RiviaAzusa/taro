import Foundation

nonisolated enum FileLinkHover: String, CaseIterable {
    case direct, command, off

    var title: String {
        switch self {
        case .direct: NSLocalizedString("Direct hover", comment: "File link preview")
        case .command: NSLocalizedString("Hold ⌘ + hover", comment: "File link preview")
        case .off: NSLocalizedString("Off", comment: "File link preview")
        }
    }

    func allows(command: Bool) -> Bool {
        self == .direct || (self == .command && command)
    }

    static func read(from defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: "Taro.fileLinkHover") ?? "") ?? .direct
    }

    static func write(_ value: Self, to defaults: UserDefaults) {
        defaults.set(value.rawValue, forKey: "Taro.fileLinkHover")
    }
}
