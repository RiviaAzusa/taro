import WebKit

final class EditorWebView: WKWebView {
    var snapshot: EditorBridgeEvent.Payload?
    var buildMenu: ((NSMenu, EditorBridgeEvent.Payload) -> Void)?

    override func rightMouseDown(with event: NSEvent) {
        snapshot = nil
        super.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        snapshot = nil
        super.mouseDown(with: event)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        menu.allowsContextMenuPlugIns = false
        menu.autoenablesItems = false
        let original = menu.items
        menu.removeAllItems()
        guard let snapshot else { return }
        self.snapshot = nil
        buildMenu?(menu, snapshot)
        guard !menu.items.isEmpty else { return }
        let allowed = original.filter {
            $0.submenu == nil && !$0.isHidden && $0.isEnabled &&
            WebKitMenuItem.allowed($0.identifier?.rawValue, tag: $0.tag, editable: snapshot.mode != .readonly,
                                   selected: snapshot.selectionText?.isEmpty == false)
        }
        if !allowed.isEmpty {
            menu.insertItem(.separator(), at: 0)
            for item in allowed.reversed() { menu.insertItem(item, at: 0) }
        }
    }
}
