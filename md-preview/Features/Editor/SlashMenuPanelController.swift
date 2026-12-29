import Cocoa

struct SlashMenuModel {
    enum Row: Equatable {
        case section(SlashMenuItem.Section)
        case item(Int)
    }

    private(set) var items: [SlashMenuItem] = []
    private(set) var rows: [Row] = []
    private(set) var selectedIndex: Int?

    var selectedItem: SlashMenuItem? {
        guard let selectedIndex, items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    var selectedRow: Int? {
        guard let selectedIndex else { return nil }
        return rows.firstIndex(of: .item(selectedIndex))
    }

    mutating func apply(_ items: [SlashMenuItem]) {
        let selectedID = selectedItem?.id
        self.items = items
        rows = []
        var section: SlashMenuItem.Section?
        for (index, item) in items.enumerated() {
            if item.section != section {
                section = item.section
                rows.append(.section(item.section))
            }
            rows.append(.item(index))
        }
        selectedIndex = selectedID.flatMap { id in items.firstIndex { $0.id == id } } ?? (items.isEmpty ? nil : 0)
    }

    mutating func select(row: Int) {
        guard rows.indices.contains(row), case .item(let index) = rows[row] else { return }
        selectedIndex = index
    }

    mutating func move(_ key: SlashMenuKeyEvent.Key) {
        guard let selectedIndex, !items.isEmpty else { return }
        switch key {
        case .up, .down:
            moveItem(by: key == .up ? -1 : 1)
        case .left, .right:
            var sections: [SlashMenuItem.Section] = []
            for item in items where !sections.contains(item.section) { sections.append(item.section) }
            guard sections.count > 1 else {
                moveItem(by: key == .left ? -1 : 1)
                return
            }
            let section = items[selectedIndex].section
            guard let sectionIndex = sections.firstIndex(of: section) else { return }
            let direction = key == .left ? -1 : 1
            let target = (sectionIndex + direction + sections.count) % sections.count
            self.selectedIndex = items.firstIndex { $0.section == sections[target] }
        default:
            break
        }
    }

    private mutating func moveItem(by offset: Int) {
        guard let selectedIndex, !items.isEmpty else { return }
        self.selectedIndex = (selectedIndex + offset + items.count) % items.count
    }
}

enum SlashMenuPlacement {
    static func frame(anchor: NSRect, size: NSSize, visibleFrame: NSRect,
                      gap: CGFloat = 6, margin: CGFloat = 8) -> NSRect {
        let width = min(size.width, max(0, visibleFrame.width - margin * 2))
        let height = min(size.height, max(0, visibleFrame.height - margin * 2))
        let minimumY = visibleFrame.minY + margin
        let belowY = anchor.minY - height - gap
        let y = belowY >= minimumY ? belowY : anchor.maxY + gap
        let x = min(max(anchor.minX, visibleFrame.minX + margin),
                    max(visibleFrame.minX + margin, visibleFrame.maxX - margin - width))
        return NSRect(x: x,
                      y: min(max(y, minimumY), max(minimumY, visibleFrame.maxY - margin - height)),
                      width: width, height: height)
    }
}

@MainActor
final class SlashMenuPanelController: NSViewController {
    var onSelect: ((SlashMenuItem) -> Void)?
    var onDismiss: (() -> Void)?

    private(set) var model = SlashMenuModel()
    private var panel: SlashMenuPanel?
    private var observers: [NSObjectProtocol] = []
    private let tableView = SlashMenuTableView()
    private let scrollView = NSScrollView()

    var selectedItem: SlashMenuItem? { model.selectedItem }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        root.layer?.cornerRadius = 12
        root.layer?.masksToBounds = true
        let container = NSView(frame: root.bounds)
        container.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: root.bounds)
            glass.autoresizingMask = [.width, .height]
            glass.style = .regular
            glass.cornerRadius = 12
            glass.contentView = container
            root.addSubview(glass)
        } else {
            let effect = NSVisualEffectView(frame: root.bounds)
            effect.autoresizingMask = [.width, .height]
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 12
            effect.layer?.masksToBounds = true
            effect.addSubview(container)
            root.addSubview(effect)
        }
        view = root

        tableView.backgroundColor = .clear
        tableView.headerView = nil
        tableView.style = .fullWidth
        tableView.intercellSpacing = .zero
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = false
        tableView.refusesFirstResponder = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(activateClickedRow)
        tableView.onHover = { [weak self] row in
            guard let self, self.model.rows.indices.contains(row) else { return }
            self.model.select(row: row)
            self.syncSelection()
        }
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("slash"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        container.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor, constant: 5),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -5),
        ])
    }

    func update(_ payload: SlashMenuUpdateEvent.Payload, relativeTo anchorView: EditorWebView) {
        guard payload.active, let items = payload.items, !items.isEmpty,
              let rect = payload.rect, let parent = anchorView.window else {
            close()
            return
        }
        loadViewIfNeeded()
        if let panel, panel.parent !== parent { close() }
        model.apply(items)
        tableView.reloadData()
        syncSelection()

        let contentHeight = model.rows.reduce(CGFloat(10)) { height, row in
            height + (row.isSection ? 22 : 32)
        }
        let size = NSSize(width: 320, height: min(340, max(44, contentHeight)))
        let local = rect.appKitRect(in: anchorView.viewportBounds, isFlipped: anchorView.isFlipped)
        let windowRect = anchorView.convert(local, to: nil)
        let anchor = parent.convertToScreen(windowRect)
        let visibleFrame = parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let frame = SlashMenuPlacement.frame(anchor: anchor, size: size, visibleFrame: visibleFrame)

        if panel == nil { makePanel(parent: parent) }
        panel?.setFrame(frame, display: true)
        panel?.invalidateShadow()
        panel?.orderFront(nil)
        syncSelection()
    }

    func handle(_ key: SlashMenuKeyEvent.Key) {
        if key == .escape {
            close()
            return
        }
        model.move(key)
        syncSelection()
    }

    func close(notifyDismissal: Bool = false) {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard let panel else { return }
        let parent = panel.parent
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentViewController = nil
        self.panel = nil
        if notifyDismissal { onDismiss?() }
    }

    private func makePanel(parent: NSWindow) {
        let panel = SlashMenuPanel(contentRect: view.bounds,
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.contentViewController = self
        parent.addChildWindow(panel, ordered: .above)
        self.panel = panel

        for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: parent, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.close(notifyDismissal: true) }
            }
            observers.append(observer)
        }
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.close(notifyDismissal: true) } }
        observers.append(observer)
    }

    private func syncSelection() {
        guard let row = model.selectedRow else { return }
        tableView.selectRowIndexes([row], byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func activateClickedRow() {
        let row = tableView.clickedRow
        guard model.rows.indices.contains(row), case .item(let index) = model.rows[row],
              model.items.indices.contains(index) else { return }
        onSelect?(model.items[index])
    }
}

extension SlashMenuModel.Row {
    var isSection: Bool {
        if case .section = self { return true }
        return false
    }
}

extension SlashMenuPanelController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard model.rows.indices.contains(row) else { return nil }
        switch model.rows[row] {
        case .section(let section):
            let label = NSTextField(labelWithString: section.title)
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            let container = NSView()
            label.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
                label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -12),
            ])
            return container
        case .item(let index):
            guard model.items.indices.contains(index) else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("SlashMenuRow")
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? SlashMenuRowView
                ?? SlashMenuRowView(identifier: identifier)
            cell.configure(model.items[index])
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard model.rows.indices.contains(row), case .item = model.rows[row] else { return false }
        model.select(row: row)
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        model.rows.indices.contains(row) && model.rows[row].isSection ? 22 : 32
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SlashMenuRowSelectionView()
    }
}

final class SlashMenuPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class SlashMenuTableView: NSTableView {
    var onHover: ((Int) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?(row(at: convert(event.locationInWindow, from: nil)))
    }
}

private final class SlashMenuRowSelectionView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
    }

    override var isEmphasized: Bool {
        get { true }
        set { }
    }
}

private final class SlashMenuRowView: NSTableCellView {
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let previewLabel = NSTextField(labelWithString: "")
    private var title = ""
    private var preview = ""

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        icon.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        previewLabel.font = .systemFont(ofSize: 11)
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.alignment = .right
        previewLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        previewLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(icon)
        addSubview(titleLabel)
        addSubview(previewLabel)
        textField = titleLabel
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 17),
            icon.heightAnchor.constraint(equalToConstant: 17),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: previewLabel.leadingAnchor, constant: -10),
            previewLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            previewLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            previewLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 144),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ item: SlashMenuItem) {
        title = item.title
        preview = item.preview ?? "/\(item.command)"
        titleLabel.stringValue = title
        previewLabel.stringValue = preview
        icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        updateColors()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    private func updateColors() {
        let selected = backgroundStyle == .emphasized
        titleLabel.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        previewLabel.textColor = selected ? .alternateSelectedControlTextColor.withAlphaComponent(0.75) : .secondaryLabelColor
        icon.contentTintColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
    }
}

extension SlashMenuItem.Section {
    var title: String {
        switch self {
        case .datetime: NSLocalizedString("Date & Time", comment: "Slash menu section")
        case .snippets: NSLocalizedString("Custom Snippets", comment: "Slash menu section")
        case .blocks: NSLocalizedString("Blocks", comment: "Slash menu section")
        case .headings: NSLocalizedString("Headings", comment: "Slash menu section")
        }
    }
}

extension SlashMenuItem {
    var title: String {
        if let snippetName { return "/\(snippetName)" }
        return switch id {
        case "file": NSLocalizedString("File Reference", comment: "Slash menu item")
        case "date": NSLocalizedString("Date", comment: "Slash menu item")
        case "time": NSLocalizedString("Time", comment: "Slash menu item")
        case "table": NSLocalizedString("Table", comment: "Slash menu item")
        case "code": NSLocalizedString("Code Block", comment: "Slash menu item")
        case "math": NSLocalizedString("Math Formula", comment: "Slash menu item")
        case "mermaid": NSLocalizedString("Mermaid Diagram", comment: "Slash menu item")
        case "hr": NSLocalizedString("Horizontal Rule", comment: "Slash menu item")
        case "quote": NSLocalizedString("Block Quote", comment: "Slash menu item")
        case "task": NSLocalizedString("Task List", comment: "Slash menu item")
        case "bullet": NSLocalizedString("Bulleted List", comment: "Slash menu item")
        case "number": NSLocalizedString("Numbered List", comment: "Slash menu item")
        case "h1", "h2", "h3", "h4", "h5", "h6":
            NSLocalizedString("Heading \(id.dropFirst())", comment: "Slash menu item")
        default: command
        }
    }

    var symbol: String {
        if snippetName != nil { return "text.alignleft" }
        return switch id {
        case "file": "doc.badge.plus"
        case "date": "calendar"
        case "time": "clock"
        case "table": "tablecells"
        case "code": "chevron.left.forwardslash.chevron.right"
        case "math": "function"
        case "mermaid": "chart.bar.fill"
        case "hr": "minus"
        case "quote": "text.quote"
        case "task": "checklist"
        case "bullet": "list.bullet"
        case "number": "list.number"
        default: "textformat.size"
        }
    }
}
