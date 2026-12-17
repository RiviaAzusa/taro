import Foundation

nonisolated enum SidebarVisibility {
    static let key = "Sidebar.IsCollapsed"

    static func read(from defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func write(_ collapsed: Bool, to defaults: UserDefaults = .standard) {
        if collapsed {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(false, forKey: key)
        }
    }
}
