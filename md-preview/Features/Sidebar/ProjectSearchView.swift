import AppKit

private func localized(_ key: String) -> String {
    NSLocalizedString(key, comment: "Project search")
}

private final class SearchTable: NSTableView {
    var open: ((Int) -> Void)?
    var disclose: ((Int, Bool) -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: open?(selectedRow)
        case 123: disclose?(selectedRow, false)
        case 124: disclose?(selectedRow, true)
        default: super.keyDown(with: event)
        }
    }
}

final class ProjectSearchView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    typealias Engine = ProjectSearchEngine

    /// One visible line: a file, or one of its hits.
    private struct Row: Equatable {
        let group: Int
        var hit: Int?
    }

    private static let summaryLimit = 2

    var onOpen: ((URL, Engine.Hit?, Bool) -> Void)?
    var root: URL? {
        didSet {
            guard root != oldValue else { return }
            warmup?.cancel()
            if let root {
                warmup = Task(priority: .utility) {
                    _ = try? await WorkspaceContentIndex.shared.snapshot(for: root)
                }
            }
            display([], empty: localized("Project Search"))
            refresh()
        }
    }
    private var warmup: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var openFirstWhenReady = false
    private var groups: [Engine.Group] = []
    private var rows: [Row] = []
    private var expanded = Set<Int>()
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
    private let table = SearchTable()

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
        table.style = .sourceList
        table.backgroundColor = .clear
        table.headerView = nil
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("result"))
        column.isEditable = false
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clicked)
        table.open = { [weak self] in self?.open(row: $0) }
        table.disclose = { [weak self] in self?.disclose(row: $0, expanded: $1) }
        scroll.documentView = table
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { warmup?.cancel(); task?.cancel() }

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
            let row = command == #selector(moveDown(_:)) ? 0 : table.numberOfRows - 1
            window?.makeFirstResponder(table)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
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
                let order = self?.order
                var previewed = false
                let results = try await Engine.search(root: root, query: query, options: options, order: order) { [weak self] partial in
                    guard !Task.isCancelled else { return }
                    previewed = true
                    self?.display(partial, empty: "", sortedBy: order)
                    self?.status.stringValue = localized("Searching…")
                }
                guard !Task.isCancelled else { return }
                self?.display(results, empty: localized("No Results"), sortedBy: order, preserve: previewed)
                if self?.openFirstWhenReady == true, !results.isEmpty { self?.open(row: 0) }
            } catch {
                if !Task.isCancelled { self?.display([], empty: localized("Invalid Regular Expression")) }
            }
        }
    }

    private func display(_ results: [Engine.Group], empty: String, sortedBy: Engine.Order? = nil, preserve: Bool = false) {
        let selected = preserve && rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
        let selectedURL = selected.map { groups[$0.group].url }
        let opened = preserve ? Set(expanded.map { groups[$0].url }) : []
        groups = sortedBy == order ? results : Engine.Group.sorted(results, by: order)
        expanded = opened.isEmpty ? [] : Set(groups.indices.filter { opened.contains(groups[$0].url) })
        rows = groups.indices.flatMap(lines)
        needsLayout = true
        message.stringValue = empty
        message.isHidden = !results.isEmpty
        status.stringValue = String(format: localized("%ld files"), results.count)
        for view in [status, expand, scroll] { view.isHidden = results.isEmpty }
        table.reloadData()
        if let selected, let group = groups.firstIndex(where: { $0.url == selectedURL }),
           let row = rows.firstIndex(of: Row(group: group, hit: selected.hit)) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
        updateExpansion()
    }

    /// The most relevant hits of a file, in document order.
    private func summary(_ file: Engine.Group) -> [Int] {
        func rank(_ index: Int) -> Int {
            switch file.hits[index].kind {
            case .heading: 0
            case .tag: 1
            case .body: 2
            }
        }
        var indices: [Int] = []
        for priority in 0...2 {
            for index in file.hits.indices where rank(index) == priority {
                indices.append(index)
                if indices.count == Self.summaryLimit { return indices.sorted() }
            }
        }
        return indices.sorted()
    }

    private func isExpandable(_ group: Int) -> Bool { groups[group].hits.count > Self.summaryLimit }

    private func lines(_ group: Int) -> [Row] {
        let file = groups[group]
        let hits = expanded.contains(group) ? Array(file.hits.indices) : summary(file)
        return [Row(group: group)] + hits.map { Row(group: group, hit: $0) }
    }

    private func updateExpansion() {
        let title = localized(expanded.isEmpty ? "Expand All" : "Collapse All")
        expand.isHidden = !groups.indices.contains(where: isExpandable)
        expand.toolTip = title
        expand.image = NSImage(systemSymbolName: expanded.isEmpty ? "chevron.down" : "chevron.up.chevron.down",
                               accessibilityDescription: title)
    }

    @objc private func toggleExpansion() {
        let selected = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
        expanded = expanded.isEmpty ? Set(groups.indices.filter(isExpandable)) : []
        rows = groups.indices.flatMap(lines)
        table.reloadData()
        if let selected, let row = rows.firstIndex(of: selected) ?? rows.firstIndex(of: Row(group: selected.group)) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateExpansion()
    }

    private func disclose(row: Int, expanded value: Bool) {
        guard rows.indices.contains(row) else { return }
        let group = rows[row].group
        guard let top = rows.firstIndex(of: Row(group: group)) else { return }
        if !value { table.selectRowIndexes(IndexSet(integer: top), byExtendingSelection: false) }
        setExpanded(group, value, top: top)
    }

    private func setExpanded(_ group: Int, _ value: Bool, top: Int) {
        guard isExpandable(group), expanded.contains(group) != value else { return }
        let file = groups[group]
        let old = lines(group).count
        let kept = Set(summary(file))
        let extra = IndexSet(file.hits.indices.filter { !kept.contains($0) }.map { top + 1 + $0 })
        if !value, extra.contains(table.selectedRow) {
            table.selectRowIndexes(IndexSet(integer: top), byExtendingSelection: false)
        }
        if value { expanded.insert(group) } else { expanded.remove(group) }
        rows.replaceSubrange(top..<top + old, with: lines(group))
        if value {
            table.insertRows(at: extra, withAnimation: .effectFade)
        } else {
            table.removeRows(at: extra, withAnimation: .effectFade)
        }
        (table.view(atColumn: 0, row: top, makeIfNecessary: false) as? SearchRow)?.setDisclosure(value)
        updateExpansion()
    }

    @objc private func clicked() { open(row: table.clickedRow) }

    private func open(row: Int) {
        guard rows.indices.contains(row) else { return }
        let file = groups[rows[row].group]
        onOpen?(file.url, rows[row].hit.map { file.hits[$0] },
                NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows[row].hit == nil else { return 22 }
        return groups[rows[row].group].parent.isEmpty ? 31 : 45
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("ProjectSearchRow")
        let view = tableView.makeView(withIdentifier: id, owner: self) as? SearchRow ?? SearchRow()
        view.identifier = id
        let group = rows[row].group
        let file = groups[group]
        view.configure(file, hit: rows[row].hit.map { file.hits[$0] })
        view.setDisclosure(rows[row].hit == nil && isExpandable(group) ? expanded.contains(group) : nil)
        view.onDisclose = { [weak self] in
            guard let self, let top = rows.firstIndex(of: Row(group: group)) else { return }
            setExpanded(group, !expanded.contains(group), top: top)
        }
        return view
    }
}

final class SearchRow: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let disclosure = NSButton()
    private let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [title, path, badge, icon, disclosure] { addSubview(view) }
        disclosure.isHidden = true
        disclosure.isBordered = false
        disclosure.imagePosition = .imageTrailing
        disclosure.imageHugsTitle = true
        disclosure.symbolConfiguration = .init(pointSize: 8, weight: .semibold)
        disclosure.target = self
        disclosure.action = #selector(disclose)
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

    var onDisclose: (() -> Void)?

    @objc private func disclose() { onDisclose?() }

    /// Turns the match count into a disclosure control. `nil` leaves a plain count.
    func setDisclosure(_ expanded: Bool?) {
        disclosure.isHidden = expanded == nil
        badge.isHidden = expanded != nil || badge.stringValue.isEmpty
        needsLayout = true
        guard let expanded, let file = result?.0 else { return }
        let label = expanded ? localized("Show Fewer Matches")
            : String(format: localized("Show All %ld Matches"), file.count)
        disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right",
                                   accessibilityDescription: nil)
        disclosure.toolTip = label
        disclosure.setAccessibilityLabel(label)
        styleDisclosure()
    }

    private func styleDisclosure() {
        let color = badge.textColor ?? .secondaryLabelColor
        disclosure.contentTintColor = color
        disclosure.attributedTitle = NSAttributedString(string: badge.stringValue, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: color
        ])
    }

    private var result: (ProjectSearchEngine.Group, ProjectSearchEngine.Hit?)?

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            if oldValue != backgroundStyle, let (file, hit) = result { configure(file, hit: hit) }
        }
    }

    func configure(document path: String) {
        result = nil
        disclosure.isHidden = true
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
        badge.isHidden = badge.stringValue.isEmpty || !disclosure.isHidden
        badge.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        styleDisclosure()
        let size: CGFloat = hit == nil ? 12.5 : 12
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let presentation = hit?.presentation
        let text = NSMutableAttributedString(string: presentation?.text ?? file.name, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: hit == nil ? .semibold : .regular),
            .foregroundColor: selected ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        for range in presentation?.ranges ?? file.filenameRanges {
            text.addAttributes([.backgroundColor: selected ? NSColor.white.withAlphaComponent(0.18) : NSColor.systemOrange.withAlphaComponent(0.23),
                                .font: NSFont.systemFont(ofSize: size, weight: .bold)], range: range)
        }
        title.attributedStringValue = text
        toolTip = presentation?.text ?? file.url.path
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let y = floor(bounds.midY) - 8
        let snippet = result?.1 != nil
        let width = snippet ? 20 : max(22, badge.intrinsicContentSize.width + 5)
        badge.frame = NSRect(x: snippet ? 0 : bounds.width - width - 3, y: y, width: width, height: 15)
        let control = ceil(disclosure.intrinsicContentSize.width) + 6
        disclosure.frame = NSRect(x: bounds.width - control, y: y - 2, width: control, height: 20)
        icon.frame = NSRect(x: 0, y: y, width: 16, height: 16)
        let left = snippet ? width + 3 : (icon.isHidden ? 0 : 21)
        var right = bounds.width
        if !disclosure.isHidden {
            right = disclosure.frame.minX - 3
        } else if !snippet, !badge.isHidden {
            right = badge.frame.minX - 3
        }
        let twoLines = !path.stringValue.isEmpty
        title.frame = NSRect(x: left, y: y + (twoLines ? 8 : 0), width: max(0, right - left), height: 17)
        path.frame = NSRect(x: left, y: y - 9, width: max(0, right - left), height: 14)
    }
}
