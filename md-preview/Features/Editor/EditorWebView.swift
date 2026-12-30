import WebKit

final class EditorWebView: WKWebView {
    var snapshot: EditorBridgeEvent.Payload?
    var buildMenu: ((NSMenu, EditorBridgeEvent.Payload) -> Void)?

    @available(macOS 26.0, *)
    func setToolbarInset(_ height: CGFloat) {
        guard obscuredContentInsets.top != height else { return }
        obscuredContentInsets = NSEdgeInsets(top: height, left: 0, bottom: 0, right: 0)
    }

    var viewportBounds: NSRect {
        guard #available(macOS 26.0, *) else { return bounds }
        let top = obscuredContentInsets.top
        return NSRect(x: bounds.minX, y: bounds.minY + (isFlipped ? top : 0),
                      width: bounds.width, height: max(0, bounds.height - top))
    }

    enum FileDrop {
        case link(URL)
        case images([PasteboardImageImporter.Item])

        @MainActor init?(_ board: NSPasteboard) {
            guard board.types?.contains(.fileURL) == true else { return nil }
            if let images = PasteboardImageImporter.items(from: board) {
                self = .images(images)
            } else if board.pasteboardItems?.count == 1,
                      let file = (board.readObjects(forClasses: [NSURL.self],
                                                  options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first,
                      !file.hasDirectoryPath, MarkdownLinkTarget.isMarkdownDocument(file) {
                self = .link(file)
            } else {
                return nil
            }
        }
    }

    var canDrop: (() -> Bool)?
    var locateDrop: ((CGPoint, @escaping (EditorBridgeEvent.DropTarget?) -> Void) -> Void)?
    var insertDrop: ((FileDrop, EditorBridgeEvent.Bookmark) -> Void)?
    private var fileDrop: FileDrop?
    private var dropSequence = 0
    private let caret = NSView()
    private let hint = NSTextField(labelWithString: NSLocalizedString("Copy to assets", comment: "Image drop preview"))

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.types?.contains(.fileURL) == true else { return super.draggingEntered(sender) }
        fileDrop = FileDrop(sender.draggingPasteboard)
        return draggingUpdated(sender)
    }

    private func location(_ sender: NSDraggingInfo) -> CGPoint {
        let point = convert(sender.draggingLocation, from: nil)
        return CGPoint(x: point.x, y: isFlipped ? point.y - viewportBounds.minY : viewportBounds.maxY - point.y)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.types?.contains(.fileURL) == true else { return super.draggingUpdated(sender) }
        guard let fileDrop, canDrop?() == true else { clearPreview(); return [] }
        dropSequence += 1
        let sequence = dropSequence
        locateDrop?(location(sender)) { [weak self] result in
            guard let self, self.dropSequence == sequence else { return }
            guard let result else { self.clearPreview(); return }
            let rect = EditorViewportRect(x: result.x, y: result.y, width: 2, height: result.height)
            self.caret.wantsLayer = true
            self.caret.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            self.caret.frame = rect.appKitRect(in: self.viewportBounds, isFlipped: self.isFlipped)
            if self.caret.superview == nil { self.addSubview(self.caret) }
            if case .images = fileDrop {
                self.hint.drawsBackground = true
                self.hint.backgroundColor = .windowBackgroundColor
                self.hint.sizeToFit()
                self.hint.setFrameOrigin(NSPoint(x: min(result.x + 8, self.bounds.width - self.hint.frame.width),
                                                 y: self.caret.frame.minY))
                if self.hint.superview == nil { self.addSubview(self.hint) }
            }
        }
        if case .link = fileDrop { return .link }
        return .copy
    }

    private func clearPreview() {
        dropSequence += 1
        caret.removeFromSuperview()
        hint.removeFromSuperview()
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard fileDrop != nil else { super.draggingExited(sender); return }
        clearPreview()
        fileDrop = nil
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard sender.draggingPasteboard.types?.contains(.fileURL) == true else { return super.prepareForDragOperation(sender) }
        return fileDrop != nil && canDrop?() == true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let drop = fileDrop else { return super.performDragOperation(sender) }
        clearPreview()
        fileDrop = nil
        guard canDrop?() == true else { return false }
        locateDrop?(location(sender)) { [weak self] result in
            guard let bookmark = result?.bookmark else { return }
            self?.insertDrop?(drop, bookmark)
        }
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        snapshot = nil
        super.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        snapshot = nil
        super.mouseDown(with: event)
    }

    /// AppKit sends willOpenMenu to the view a menu pops up in, and this view
    /// rebuilds every such menu as a context menu. Present from the superview.
    func popUp(_ menu: NSMenu, at point: NSPoint) {
        guard let superview else { return }
        menu.popUp(positioning: nil, at: convert(point, to: superview), in: superview)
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
