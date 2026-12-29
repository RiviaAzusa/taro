import AppKit

private func localized(_ key: String) -> String {
    NSLocalizedString(key, comment: "Project search")
}

private final class SearchOutline: NSOutlineView {
    var open: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: open?(selectedRow)
        case 123:
            guard let item = item(atRow: selectedRow) else { return }
            let group = parent(forItem: item) ?? item
            collapseItem(group)
            selectRowIndexes(IndexSet(integer: row(forItem: group)), byExtendingSelection: false)
        case 124: expandItem(item(atRow: selectedRow))
        default: super.keyDown(with: event)
        }
    }
}

final class ProjectSearchView: NSView, NSTextFieldDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate {
    typealias Engine = ProjectSearchEngine

    private final class Node {
        let file: Engine.Group
        let hit: Engine.Hit?
        lazy var children = file.hits.map { Node(file, hit: $0) }

        init(_ file: Engine.Group, hit: Engine.Hit? = nil) {
            self.file = file
            self.hit = hit
        }
    }

    var onOpen: ((URL, Engine.Hit?, Bool) -> Void)?
    var root: URL? { didSet { if root != oldValue { refresh() } } }
    private var task: Task<Void, Never>?
    private var groups: [Node] = []
    private var expandingAll = false
    private var order = Engine.Order.relevance
    private let box = NSBox()
    private let icon = NSImageView()
    let field = NSTextField()
    private(set) var toggles: [NSButton] = []
    private(set) var scopes: [NSButton] = []
    private let status = NSTextField(labelWithString: "")
    private let expand = NSButton()
    private let sort = NSButton()
    private let message = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let outline = SearchOutline()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        box.boxType = .custom
        box.cornerRadius = 9
        box.fillColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? .white.withAlphaComponent(0.06) : .white.withAlphaComponent(0.72)
        }
        box.borderWidth = 1
        box.borderColor = .separatorColor
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.placeholderString = localized("Search")
        field.setAccessibilityLabel(localized("Project Search"))
        field.delegate = self
        field.font = .systemFont(ofSize: 13)
        for view in [box, icon, field, status, expand, sort, scroll, message] { addSubview(view) }
        for (title, tip) in zip(["Aa", "ab", ".*"], ["Case Sensitive", "Whole Word", "Regular Expression"]) {
            let button = makeButton(title)
            button.toolTip = localized(tip)
            button.setAccessibilityLabel(button.toolTip)
            toggles.append(button)
        }
        scopes = ["All", "Files", "Headings", "Tags", "Body"].map { makeButton(localized($0)) }
        scopes[0].state = .on
        for label in [status, message] {
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        status.font = .systemFont(ofSize: 11)
        message.alignment = .center
        for button in [expand, sort] {
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.target = self
        }
        sort.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: localized("Sort"))
        sort.toolTip = localized("Sort")
        sort.action = #selector(showSort)
        expand.action = #selector(toggleExpansion)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.headerView = nil
        outline.indentationPerLevel = 13
        outline.intercellSpacing = .zero
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("result"))
        column.isEditable = false
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.delegate = self
        outline.dataSource = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.open = { [weak self] in self?.open(row: $0) }
        scroll.documentView = outline
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { task?.cancel() }

    private func makeButton(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(changeOption))
        button.isBordered = false
        button.setButtonType(.pushOnPushOff)
        button.font = .systemFont(ofSize: 11, weight: .medium)
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        addSubview(button)
        return button
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        box.frame = NSRect(x: 10, y: 10, width: width - 20, height: 32)
        icon.frame = NSRect(x: 18, y: 19, width: 14, height: 14)
        field.frame = NSRect(x: 35, y: 17, width: width - 124, height: 19)
        for (index, button) in toggles.enumerated() {
            button.frame = NSRect(x: width - 88 + CGFloat(index * 25), y: 15, width: 24, height: 22)
        }
        let widths = scopes.map { ceil(($0.title as NSString).size(withAttributes: [.font: $0.font!]).width) }
        let padding = (width - 20 - widths.reduce(0, +)) / CGFloat(scopes.count)
        var x: CGFloat = 10
        for (button, size) in zip(scopes, widths) {
            button.frame = NSRect(x: x.rounded(), y: 49, width: (x + size + padding).rounded() - x.rounded(), height: 23)
            x += size + padding
        }
        status.frame = NSRect(x: 14, y: 82, width: width - 78, height: 17)
        expand.frame = NSRect(x: width - 59, y: 78, width: 24, height: 22)
        sort.frame = NSRect(x: width - 34, y: 78, width: 24, height: 22)
        scroll.frame = NSRect(x: 0, y: 105, width: width, height: max(0, bounds.height - 105))
        message.frame = NSRect(x: 10, y: max(106, bounds.midY), width: width - 20, height: 20)
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        for button in toggles + scopes {
            let active = button.state == .on
            button.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
            button.layer?.backgroundColor = active ? NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor : nil
        }
    }

    func searchTag(_ tag: String) {
        field.stringValue = tag.contains(where: \.isWhitespace) ? "tag:\"#\(tag)\"" : "tag:#\(tag)"
        for button in toggles { button.state = .off }
        changeOption(scopes[0])
        focus()
    }

    func focus() {
        field.selectText(nil)
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText(), !groups.isEmpty else { return false }
        switch command {
        case #selector(moveDown(_:)), #selector(moveUp(_:)):
            let row = command == #selector(moveDown(_:)) ? 0 : outline.numberOfRows - 1
            window?.makeFirstResponder(outline)
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outline.scrollRowToVisible(row)
        case #selector(insertNewline(_:)): open(row: 0)
        default: return false
        }
        return true
    }

    @objc private func changeOption(_ sender: NSButton) {
        if scopes.contains(sender) {
            for button in scopes { button.state = button === sender ? .on : .off }
        }
        refresh()
    }

    private func refresh() {
        task?.cancel()
        updateColors()
        let query = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let root else {
            display([], empty: localized("Project Search"))
            return
        }
        let options = Engine.Options(scope: Engine.Scope(rawValue: scopes.firstIndex { $0.state == .on } ?? 0) ?? .all,
                                     caseSensitive: toggles[0].state == .on, wholeWord: toggles[1].state == .on,
                                     regex: toggles[2].state == .on)
        display([], empty: localized("Searching…"))
        task = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(120))
                let results = try await Engine.search(root: root, query: query, options: options)
                guard !Task.isCancelled else { return }
                self?.display(results, empty: localized("No Results"))
            } catch {
                if !Task.isCancelled { self?.display([], empty: localized("Invalid Regular Expression")) }
            }
        }
    }

    private func display(_ results: [Engine.Group], empty: String) {
        groups = Engine.Group.sorted(results, by: order).map { Node($0) }
        message.stringValue = empty
        message.isHidden = !results.isEmpty
        status.stringValue = String(format: localized("%ld files · %ld matches"), results.count, results.reduce(0) { $0 + $1.count })
        for view in [status, expand, sort, scroll] { view.isHidden = results.isEmpty }
        outline.reloadData()
        updateExpansion()
    }

    private func updateExpansion() {
        guard !expandingAll else { return }
        let expanded = outline.numberOfRows > groups.count
        expand.isEnabled = groups.contains { !$0.file.hits.isEmpty }
        expand.toolTip = localized(expanded ? "Collapse All" : "Expand All")
        expand.image = NSImage(systemSymbolName: expanded ? "chevron.up.chevron.down" : "chevron.down",
                               accessibilityDescription: expand.toolTip)
    }

    @objc private func toggleExpansion() {
        setExpanded(outline.numberOfRows == groups.count)
    }

    private func setExpanded(_ expanded: Bool) {
        expandingAll = true
        if expanded {
            outline.expandItem(nil, expandChildren: true)
        } else {
            outline.collapseItem(nil, collapseChildren: true)
        }
        expandingAll = false
        updateExpansion()
    }

    @objc private func showSort() {
        let menu = NSMenu()
        for (index, title) in ["Relevance", "Recently Modified", "File Name"].enumerated() {
            let item = menu.addItem(withTitle: localized(title), action: #selector(changeSort), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = order.rawValue == index ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sort.bounds.maxY), in: sort)
    }

    @objc private func changeSort(_ sender: NSMenuItem) {
        guard let order = Engine.Order(rawValue: sender.tag) else { return }
        self.order = order
        display(groups.map(\.file), empty: localized("No Results"))
    }

    @objc private func clicked() { open(row: outline.clickedRow) }

    private func open(row: Int) {
        guard row >= 0, let node = outline.item(atRow: row) as? Node else { return }
        onOpen?(node.file.url, node.hit, NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    func outlineViewItemDidExpand(_ notification: Notification) { updateExpansion() }
    func outlineViewItemDidCollapse(_ notification: Notification) { updateExpansion() }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return groups.count }
        return node.hit == nil ? node.file.hits.count : 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? groups[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        self.outlineView(outlineView, numberOfChildrenOfItem: item) > 0
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let node = item as? Node else { return 26 }
        return node.hit == nil ? (node.file.parent.isEmpty ? 34 : 44) : 26
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("ProjectSearchRow")
        let row = outlineView.makeView(withIdentifier: id, owner: self) as? SearchRow ?? SearchRow()
        row.identifier = id
        row.configure(node.file, hit: node.hit)
        return row
    }
}

final class SearchRow: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [title, path, badge, icon] { addSubview(view) }
        title.lineBreakMode = .byTruncatingTail
        path.lineBreakMode = .byTruncatingMiddle
        path.font = .systemFont(ofSize: 10.5)
        path.textColor = .secondaryLabelColor
        badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.textColor = .secondaryLabelColor
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 5
        icon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(document path: String) {
        let file = path as NSString
        title.stringValue = file.lastPathComponent
        title.font = .systemFont(ofSize: 12.5, weight: .medium)
        self.path.stringValue = file.deletingLastPathComponent
        badge.isHidden = true
        toolTip = path
        needsLayout = true
    }

    func configure(_ file: ProjectSearchEngine.Group, hit: ProjectSearchEngine.Hit?) {
        icon.isHidden = hit != nil
        path.stringValue = hit == nil ? file.parent : ""
        switch hit?.kind {
        case .heading(let level, _): badge.stringValue = "H\(level)"
        case .tag: badge.stringValue = "#"
        case .body: badge.stringValue = ""
        case nil: badge.stringValue = String(file.count)
        }
        badge.isHidden = badge.stringValue.isEmpty
        let size: CGFloat = hit == nil ? 12.5 : 12
        let text = NSMutableAttributedString(string: hit?.text ?? file.name, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: hit == nil ? .semibold : .regular),
            .foregroundColor: NSColor.labelColor
        ])
        for range in hit?.ranges ?? file.filenameRanges {
            text.addAttributes([.backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.21),
                                .font: NSFont.systemFont(ofSize: size, weight: .semibold)], range: range)
        }
        title.attributedStringValue = text
        toolTip = hit?.text ?? file.url.path
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let y = floor(bounds.midY) - 8
        let width = max(22, badge.intrinsicContentSize.width + 7)
        badge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        badge.frame = NSRect(x: icon.isHidden ? 0 : bounds.width - width - 3, y: y, width: width, height: 15)
        icon.frame = NSRect(x: 0, y: y, width: 16, height: 16)
        let left = icon.isHidden ? (badge.isHidden ? 0 : width + 4) : 20
        let right = icon.isHidden || badge.isHidden ? bounds.width : badge.frame.minX - 3
        let twoLines = !path.stringValue.isEmpty
        title.frame = NSRect(x: left, y: y + (twoLines ? 7 : 0), width: max(0, right - left), height: 17)
        path.frame = NSRect(x: left, y: y - 8, width: max(0, right - left), height: 14)
    }
}
