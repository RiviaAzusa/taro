import WebKit

@MainActor
enum EditorWebConfiguration {
    static func make() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        disableTextExtraction(in: config.preferences)
        return config
    }

    static func disableTextExtraction(in preferences: NSObject) {
        let setter = NSSelectorFromString("_setTextExtractionEnabled:")
        guard preferences.responds(to: setter), let implementation = preferences.method(for: setter) else { return }
        typealias SetEnabled = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        unsafeBitCast(implementation, to: SetEnabled.self)(preferences, setter, false)
    }
}
