import Foundation

enum ContentWidthSetting: String, CaseIterable {
    case normal
    case fullWidth

    private static let defaultsKey = "MarkdownPreview.contentWidth"

    static var current: ContentWidthSetting {
        get {
            UserDefaults.standard.string(forKey: defaultsKey)
                .flatMap(ContentWidthSetting.init(rawValue:)) ?? .normal
        }
        set {
            if newValue == .normal {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            } else {
                UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
            }
        }
    }

    var title: String {
        switch self {
        case .normal: return NSLocalizedString("Normal", comment: "Content width")
        case .fullWidth: return NSLocalizedString("Full Width", comment: "Content width")
        }
    }

}
