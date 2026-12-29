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
        let preview: [Int]
        var remaining: Int { preview.isEmpty ? 0 : file.hits.count - preview.count }
        lazy var children = file.hits.indices.compactMap { index in
            preview.contains(index) ? nil : Node(file, hit: file.hits[index])
        }

        init(_ file: Engine.Group, hit: Engine.Hit? = nil, preview: [Int] = []) {
            self.file = file
            self.hit = hit
            self.preview = preview
        }

        static func rows(_ file: Engine.Group) -> [Node] {
            // Pick the first two by relevance. Defer the rest until expansion.
            var preview: [Int] = []
            for priority in [2, 1, 0] {
                for index in file.hits.indices where rank(file.hits[index]) == priority {
                    preview.append(index)
                    if preview.count == 2 { break }
                }
                if preview.count == 2 { break }
            }
            var rows = [Node(file)]
            rows += preview.map { Node(file, hit: file.hits[$0]) }
            if file.hits.count > 2 { rows.append(Node(file, preview: preview)) }
            return rows
        }

        private static func rank(_ hit: Engine.Hit) -> Int {
            switch hit.kind {
            case .heading: 2
            case .tag: 1
            case .body: 0
            }
        }
    }

    var onOpen: ((URL, Engine.Hit?, Bool) -> Void)?
    var root: URL? {
        didSet {
            guard root != oldValue else { return }
            display([], empty: localized("Project Search"))
            refresh()
        }
    }
    private var task: Task<Void, Never>?
    private var openFirstWhenReady = false
    private var groups: [Engine.Group] = []
    private var rows: [Node] = []
    private var expandingAll = false
    private var order = Engine.Order.relevance
    private let box = NSBox()
    private let clear = NSButton()
    let filter = NSButton()
    let menuOptions = NSMenu()
    private(set) var chips: [NSButton] = []
    private var sorts: [NSMenuItem] = []
    private let symbols = ["Aa", "ab", ".*"]
    private var conditions: [NSMenuItem] { Array(scopes.dropFirst()) + toggles + Array(sorts.dropFirst()) }
    private let icon = NSImageView()
    let field = NSTextField()
    private(set) var toggles: [NSMenuItem] = []
    private(set) var scopes: [NSMenuItem] = []
    private let status = NSTextField(labelWithString: "")
    private let expand = NSButton()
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
        box.borderWidth = 0.75
        clear.isBordered = false
        clear.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: localized("Clear Search"))
        clear.contentTintColor = .tertiaryLabelColor
        clear.target = self
        clear.action = #selector(clearSearch)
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
        for view in [box, icon, field, clear, filter, status, expand, scroll, message] { addSubview(view) }
        menuOptions.autoenablesItems = false
        scopes = section("Search Scope", ["All", "Files", "Headings", "Tags", "Body"])
        toggles = section("Match Options", ["Case Sensitive", "Whole Word", "Regular Expression"])
        for (item, symbol) in zip(toggles, symbols) {
            item.title = symbol + "   " + item.title
        }
        sorts = section("Sort", ["Relevance", "Recently Modified", "File Name"])
        scopes[0].state = .on
        sorts[0].state = .on
        for label in [status, message] {
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        message.alignment = .center
        for button in [expand, filter] {
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.target = self
        }
        filter.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: localized("Search Filters"))
        filter.toolTip = localized("Search Filters")
        filter.action = #selector(showFilters)
        expand.action = #selector(toggleExpansion)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.headerView = nil
        outline.indentationPerLevel = 0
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

    private func section(_ title: String, _ labels: [String]) -> [NSMenuItem] {
        if !menuOptions.items.isEmpty { menuOptions.addItem(.separator()) }
        menuOptions.addItem(.sectionHeader(title: localized(title)))
        return labels.map {
            let item = menuOptions.addItem(withTitle: localized($0), action: #selector(changeOption), keyEquivalent: "")
            item.target = self
            return item
        }
    }

    @objc private func showFilters() {
        menuOptions.popUp(positioning: nil, at: NSPoint(x: 0, y: filter.bounds.maxY + 4), in: filter)
    }

    private func updateChips() {
        chips.forEach { $0.removeFromSuperview() }
        chips = conditions.enumerated().compactMap { index, item in
            guard item.state == .on else { return nil }
            let label = toggles.firstIndex(of: item).map { symbols[$0] } ?? item.title
            let chip = NSButton(title: label + " ×", target: self, action: #selector(removeChip))
            chip.tag = index
            chip.toolTip = item.title
            chip.setAccessibilityLabel(String(format: localized("Remove %@"), item.title))
            chip.font = .systemFont(ofSize: 10.5, weight: .medium)
            chip.isBordered = false
            chip.lineBreakMode = .byTruncatingMiddle
            chip.wantsLayer = true
            chip.layer?.cornerRadius = 9
            addSubview(chip)
            return chip
        }
        filter.contentTintColor = chips.isEmpty ? .secondaryLabelColor : .controlAccentColor
        needsLayout = true
    }

    @objc private func removeChip(_ sender: NSButton) {
        let item = conditions[sender.tag]
        changeOption(scopes.contains(item) ? scopes[0] : sorts.contains(item) ? sorts[0] : item)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        box.frame = NSRect(x: 10, y: 10, width: width - 20, height: 32)
        icon.frame = NSRect(x: 18, y: 19, width: 14, height: 14)
        filter.frame = NSRect(x: width - 40, y: 14, width: 24, height: 24)
        clear.frame = NSRect(x: width - 63, y: 16, width: 19, height: 20)
        field.frame = NSRect(x: 35, y: 17, width: max(0, width - (clear.isHidden ? 78 : 101)), height: 19)
        var y: CGFloat = 46
        if !chips.isEmpty {
            var x: CGFloat = 12
            let available = width - 24 - CGFloat(chips.count - 1) * 4
            let sizes = chips.map { ceil($0.intrinsicContentSize.width) + 10 }
            let total = sizes.reduce(0, +)
            for (chip, size) in zip(chips, sizes) {
                let w = min(size, floor(size * available / total))
                chip.frame = NSRect(x: x, y: y, width: w, height: 19)
                chip.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.11).cgColor
                x += w + 4
            }
            y += 23
        }
        status.frame = NSRect(x: 14, y: y + 3, width: width - 55, height: 17)
        expand.frame = NSRect(x: width - 38, y: y, width: 24, height: 21)
        if !groups.isEmpty { y += 22 }
        scroll.frame = NSRect(x: 0, y: y, width: width, height: max(0, bounds.height - y))
        message.frame = NSRect(x: 10, y: max(y, bounds.midY), width: width - 20, height: 20)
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

    @objc private func clearSearch() {
        field.stringValue = ""
        refresh()
        focus()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        box.borderColor = .controlAccentColor.withAlphaComponent(0.55)
    }

    func controlTextDidEndEditing(_ obj: Notification) { box.borderColor = .separatorColor }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if command == #selector(insertNewline(_:)), task != nil {
            openFirstWhenReady = true
            return true
        }
        guard !groups.isEmpty else { return false }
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

    @objc func changeOption(_ sender: NSMenuItem) {
        if let index = sorts.firstIndex(of: sender), let order = Engine.Order(rawValue: index) {
            self.order = order
            for item in sorts { item.state = item === sender ? .on : .off }
            if !groups.isEmpty { display(groups, empty: localized("No Results")) }
        } else {
            if scopes.contains(sender) {
                for item in scopes { item.state = item === sender ? .on : .off }
            } else {
                sender.state = sender.state == .on ? .off : .on
            }
            refresh()
        }
        updateChips()
    }

    private func refresh() {
        task?.cancel()
        task = nil
        openFirstWhenReady = false
        clear.isHidden = field.stringValue.isEmpty
        needsLayout = true
        let query = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let root else {
            display([], empty: localized("Project Search"))
            return
        }
        let options = Engine.Options(scope: Engine.Scope(rawValue: scopes.firstIndex { $0.state == .on } ?? 0) ?? .all,
                                     caseSensitive: toggles[0].state == .on, wholeWord: toggles[1].state == .on,
                                     regex: toggles[2].state == .on)
        task = Task { [weak self] in
            let loading = Task { [weak self] in
                try await Task.sleep(for: .milliseconds(180))
                guard let self else { return }
                let label = self.groups.isEmpty ? self.message : self.status
                label.stringValue = localized("Searching…")
            }
            defer {
                loading.cancel()
                if !Task.isCancelled { self?.task = nil }
            }
            do {
                try await Task.sleep(for: .milliseconds(85))
                let results = try await Engine.search(root: root, query: query, options: options)
                guard !Task.isCancelled else { return }
                self?.display(results, empty: localized("No Results"))
                if self?.openFirstWhenReady == true, !results.isEmpty { self?.open(row: 0) }
            } catch {
                if !Task.isCancelled { self?.display([], empty: localized("Invalid Regular Expression")) }
            }
        }
    }

    private func display(_ results: [Engine.Group], empty: String) {
        groups = Engine.Group.sorted(results, by: order)
        rows = groups.flatMap(Node.rows)
        needsLayout = true
        message.stringValue = empty
        message.isHidden = !results.isEmpty
        status.stringValue = String(format: localized("%ld files"), results.count)
        for view in [status, expand, scroll] { view.isHidden = results.isEmpty }
        outline.reloadData()
        updateExpansion()
    }

    private func updateExpansion() {
        guard !expandingAll else { return }
        let expanded = outline.numberOfRows > rows.count
        expand.isHidden = !groups.contains { $0.hits.count > 2 }
        expand.toolTip = localized(expanded ? "Collapse All" : "Expand All")
        expand.image = NSImage(systemSymbolName: expanded ? "chevron.up.chevron.down" : "chevron.down",
                               accessibilityDescription: expand.toolTip)
    }

    @objc private func toggleExpansion() {
        setExpanded(outline.numberOfRows == rows.count)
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

    @objc private func clicked() { open(row: outline.clickedRow) }

    private func open(row: Int) {
        guard row >= 0, let node = outline.item(atRow: row) as? Node else { return }
        if node.remaining > 0 {
            if outline.isItemExpanded(node) { outline.collapseItem(node) }
            else { outline.expandItem(node) }
            return
        }
        onOpen?(node.file.url, node.hit, NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    func outlineViewItemDidExpand(_ notification: Notification) { updateExpansion() }
    func outlineViewItemDidCollapse(_ notification: Notification) { updateExpansion() }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return rows.count }
        return node.remaining
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? rows[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        self.outlineView(outlineView, numberOfChildrenOfItem: item) > 0
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let node = item as? Node else { return 26 }
        if node.remaining > 0 { return 23 }
        return node.hit == nil ? (node.file.parent.isEmpty ? 31 : 45) : 22
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        if node.remaining > 0 {
            let label = NSTextField(labelWithString: String(format: localized("%ld more matches"), node.remaining))
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            return label
        }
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
    private let guide = HairlineSeparator()
    private let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [title, path, badge, icon, guide] { addSubview(view) }
        guide.isHidden = true
        guide.alphaValue = 0.55
        title.lineBreakMode = .byTruncatingTail
        path.lineBreakMode = .byTruncatingMiddle
        path.font = .systemFont(ofSize: 10.5)
        path.textColor = .secondaryLabelColor
        badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        badge.textColor = .secondaryLabelColor
        badge.alignment = .center
        icon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
    }

    required init?(coder: NSCoder) { fatalError() }

    private var result: (ProjectSearchEngine.Group, ProjectSearchEngine.Hit?)?

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            if oldValue != backgroundStyle, let (file, hit) = result { configure(file, hit: hit) }
        }
    }

    func configure(document path: String) {
        result = nil
        guide.isHidden = true
        icon.isHidden = false
        let file = path as NSString
        title.stringValue = file.lastPathComponent
        title.font = .systemFont(ofSize: 12.5, weight: .medium)
        self.path.stringValue = file.deletingLastPathComponent
        badge.isHidden = true
        toolTip = path
        needsLayout = true
    }

    func configure(_ file: ProjectSearchEngine.Group, hit: ProjectSearchEngine.Hit?) {
        result = (file, hit)
        let selected = backgroundStyle == .emphasized
        icon.isHidden = true
        path.textColor = selected ? .alternateSelectedControlTextColor : .tertiaryLabelColor
        path.stringValue = hit == nil ? file.parent : ""
        switch hit?.kind {
        case .heading(let level, _): badge.stringValue = "H\(level)"
        case .tag: badge.stringValue = "#"
        case .body: badge.stringValue = ""
        case nil: badge.stringValue = file.count > 99 ? "99+" : String(file.count)
        }
        badge.isHidden = badge.stringValue.isEmpty
        guide.isHidden = !badge.isHidden
        badge.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        let size: CGFloat = hit == nil ? 12.5 : 12
        let text = NSMutableAttributedString(string: hit?.text ?? file.name, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: hit == nil ? .semibold : .regular),
            .foregroundColor: selected ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor
        ])
        for range in hit?.ranges ?? file.filenameRanges {
            text.addAttributes([.backgroundColor: selected ? NSColor.white.withAlphaComponent(0.18) : NSColor.systemOrange.withAlphaComponent(0.23),
                                .font: NSFont.systemFont(ofSize: size, weight: .bold)], range: range)
        }
        title.attributedStringValue = text
        toolTip = hit?.text ?? file.url.path
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let y = floor(bounds.midY) - 8
        let snippet = result?.1 != nil
        let width = snippet ? 20 : max(22, badge.intrinsicContentSize.width + 5)
        guide.frame = NSRect(x: 10, y: y, width: 1, height: 16)
        badge.frame = NSRect(x: snippet ? 0 : bounds.width - width - 3, y: y, width: width, height: 15)
        icon.frame = NSRect(x: 0, y: y, width: 16, height: 16)
        let left = snippet ? width + 3 : (icon.isHidden ? 0 : 21)
        let right = snippet || badge.isHidden ? bounds.width : badge.frame.minX - 3
        let twoLines = !path.stringValue.isEmpty
        title.frame = NSRect(x: left, y: y + (twoLines ? 8 : 0), width: max(0, right - left), height: 17)
        path.frame = NSRect(x: left, y: y - 9, width: max(0, right - left), height: 14)
    }
}
