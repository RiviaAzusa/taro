import Foundation

enum ContentWidthSetting: String, CaseIterable, Equatable {
    case normal
    case fullWidth

    static let defaultsKey = "MarkdownPreview.contentWidth"

    static var current: ContentWidthSetting {
        get { read(from: .standard) }
        set { write(newValue, to: .standard) }
    }

    static func read(from defaults: UserDefaults?) -> ContentWidthSetting {
        defaults?.string(forKey: defaultsKey)
            .flatMap(ContentWidthSetting.init(rawValue:)) ?? .normal
    }

    static func write(_ setting: ContentWidthSetting, to defaults: UserDefaults?) {
        if setting == .normal {
            defaults?.removeObject(forKey: defaultsKey)
        } else {
            defaults?.set(setting.rawValue, forKey: defaultsKey)
        }
    }

    var title: String {
        switch self {
        case .normal: return NSLocalizedString("Normal", comment: "Content width")
        case .fullWidth: return NSLocalizedString("Full Width", comment: "Content width")
        }
    }

}
