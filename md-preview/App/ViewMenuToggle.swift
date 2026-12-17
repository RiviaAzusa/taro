//
//  ViewMenuToggle.swift
//  md-preview
//
//  The two View menu items that switch a window pane — the sidebar and the
//  inspector. Neither carries a check mark, as in Safari: the title names
//  what the click will do, so it has to follow the pane it switches.
//

import Foundation

enum ViewMenuToggle {
    case sidebar
    case inspector

    /// Localization key for the title, given whether the pane is on screen.
    func titleKey(isVisible: Bool) -> String {
        switch (self, isVisible) {
        case (.sidebar, true): return "Hide Sidebar"
        case (.sidebar, false): return "Show Sidebar"
        case (.inspector, true): return "Hide Inspector"
        case (.inspector, false): return "Show Inspector"
        }
    }

    func title(isVisible: Bool) -> String {
        NSLocalizedString(titleKey(isVisible: isVisible), comment: "View menu")
    }

    var symbolName: String {
        switch self {
        case .sidebar: return "sidebar.leading"
        case .inspector: return "sidebar.trailing"
        }
    }
}
