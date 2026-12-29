import AppKit
import CoreServices

private func localized(_ key: String) -> String {
    NSLocalizedString(key, comment: "Project tags")
}

final class ProjectTagsView: NSView, NSSearchFieldDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate {
    typealias Node = ProjectTagIndex.Node

    var onOpen: ((URL, Bool) -> Void)?
    var onSearch: ((String) -> Void)?
    var root: URL? {
        didSet {
            guard root != oldValue else { return }
            stop()
            filter.stringValue = ""
            selectedPath = nil
            display(ProjectTagIndex())
            start()
        }
    }

    private var stream: FSEventStreamRef?
    private var task: Task<Void, Never>?
    private var index = ProjectTagIndex()
    private var order = ProjectTagIndex.Order.count
    private var roots: [Node] = []
    private var selectedPath: String?
    private var files: [String] = []
    private var reloading = false

    private let filter = NSSearchField()
    private let sort = NSButton()
    private let message = NSTextField(labelWithString: "")
    private let treeScroll = NSScrollView()
    let tree = NSOutlineView()
    private let divider = NSBox()
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let search = NSButton()
    private let listScroll = NSScrollView()
    let list = NSTableView()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        filter.placeholderString = localized("Filter tags")
        filter.delegate = self
        filter.font = .systemFont(ofSize: 13)
        for (button, symbol, label) in [(sort, "arrow.up.arrow.down", "Sort"), (search, "magnifyingglass", "Search in Project")] {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: localized(label))
            button.toolTip = localized(label)
            button.contentTintColor = .secondaryLabelColor
            button.target = self
        }
        sort.action = #selector(showSort)
        search.action = #selector(searchTag)
        divider.boxType = .separator
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        count.font = .systemFont(ofSize: 11, weight: .medium)
        count.textColor = .secondaryLabelColor
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        for view in [filter, sort, treeScroll, message, divider, title, count, search, listScroll] { addSubview(view) }

        for (table, scroll) in [(tree, treeScroll), (list, listScroll)] {
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            table.style = .sourceList
            table.backgroundColor = .clear
            table.headerView = nil
            table.intercellSpacing = .zero
            table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            let column = NSTableColumn(identifier: .init("item"))
            column.isEditable = false
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            scroll.documentView = table
        }
        tree.outlineTableColumn = tree.tableColumns.first
        tree.indentationPerLevel = 14
        tree.rowHeight = 29
        tree.dataSource = self
        tree.delegate = self
        list.rowHeight = 42
        list.dataSource = self
        list.delegate = self
        list.target = self
        list.action = #selector(openFile)
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width
        let split = files.isEmpty ? bounds.height : floor(bounds.height * 0.60)
        filter.frame = NSRect(x: 11, y: 11, width: max(0, w - 49), height: 26)
        sort.frame = NSRect(x: w - 35, y: 12, width: 25, height: 24)
        treeScroll.frame = NSRect(x: 0, y: 46, width: w, height: max(0, split - 46))
        message.frame = NSRect(x: 10, y: bounds.midY, width: max(0, w - 20), height: 20)
        divider.frame = NSRect(x: 12, y: split, width: max(0, w - 24), height: 1)
        let countWidth = count.intrinsicContentSize.width
        title.frame = NSRect(x: 14, y: split + 10, width: max(0, w - 60 - countWidth), height: 18)
        count.frame = NSRect(x: w - 42 - countWidth, y: split + 11, width: countWidth, height: 16)
        search.frame = NSRect(x: w - 35, y: split + 6, width: 24, height: 24)
        listScroll.frame = NSRect(x: 0, y: split + 36, width: w, height: max(0, bounds.height - split - 36))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { start() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        stop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        start()
    }

    isolated deinit { stop() }

    private func start() {
        guard let root, window != nil, !isHiddenOrHasHiddenAncestor, stream == nil else { return }
        // Delivery and invalidation both run on the main queue. The stream never retains the view.
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            MainActor.assumeIsolated {
                Unmanaged<ProjectTagsView>.fromOpaque(info).takeUnretainedValue().refresh()
            }
        }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35, 0)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
        refresh()
    }

    private func stop() {
        task?.cancel()
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func refresh() {
        guard let root else { return }
        task?.cancel()
        task = Task { [weak self] in
            guard let index = try? await ProjectTagIndex.scan(root: root), !Task.isCancelled else { return }
            self?.display(index)
        }
    }

    func display(_ index: ProjectTagIndex) {
        self.index = index
        reload()
    }

    func focus() { window?.makeFirstResponder(tree) }

    func select(_ tag: String) {
        selectedPath = tag
        filter.stringValue = ""
        reload()
        focus()
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    private func reload() {
        let query = filter.stringValue.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "#")))
        let collapsed = Set((0..<tree.numberOfRows).compactMap { tree.item(atRow: $0) as? Node }
            .filter { !$0.children.isEmpty && !tree.isItemExpanded($0) }.map(\.path))
        roots = index.tree(filter: query, order: order)
        message.stringValue = localized(query.isEmpty ? "No tags" : "No matching tags")
        message.isHidden = !roots.isEmpty
        reloading = true
        tree.deselectAll(nil)
        tree.reloadData()
        tree.expandItem(nil, expandChildren: true)
        if query.isEmpty {
            for row in (0..<tree.numberOfRows).reversed() {
                guard let node = tree.item(atRow: row) as? Node, collapsed.contains(node.path),
                      selectedPath?.hasPrefix(node.path + "/") != true else { continue }
                tree.collapseItem(node)
            }
        }
        for row in 0..<tree.numberOfRows where (tree.item(atRow: row) as? Node)?.path == selectedPath {
            tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tree.scrollRowToVisible(row)
            break
        }
        reloading = false
        updateFiles()
    }

    private var selection: Node? { tree.item(atRow: tree.selectedRow) as? Node }

    private func updateFiles() {
        files = selection?.documents.sorted { $0.localizedStandardCompare($1) == .orderedAscending } ?? []
        title.stringValue = "#" + (selection?.path ?? "")
        count.stringValue = String(files.count)
        for view in [divider, title, count, search, listScroll] { view.isHidden = files.isEmpty }
        list.reloadData()
        needsLayout = true
    }

    @objc private func showSort() {
        let menu = NSMenu()
        for (index, title) in ["By Document Count", "By Name"].enumerated() {
            let item = menu.addItem(withTitle: localized(title), action: #selector(changeSort), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = order.rawValue == index ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sort.bounds.maxY), in: sort)
    }

    @objc private func changeSort(_ sender: NSMenuItem) {
        guard let order = ProjectTagIndex.Order(rawValue: sender.tag) else { return }
        self.order = order
        reload()
    }

    @objc private func searchTag() {
        if let selection { onSearch?(selection.path) }
    }

    @objc private func openFile() {
        guard let root, files.indices.contains(list.clickedRow) else { return }
        onOpen?(root.appending(path: files[list.clickedRow]), NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !reloading else { return }
        selectedPath = selection?.path
        updateFiles()
        if !files.isEmpty { list.scrollRowToVisible(0) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Node)?.children ?? roots)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Node)?.children.isEmpty == false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("tag")
        let row = tree.makeView(withIdentifier: id, owner: self) as? TagRow ?? TagRow()
        row.identifier = id
        row.label.stringValue = node.name
        row.badge.stringValue = String(node.documents.count)
        row.toolTip = "#" + node.path
        row.needsLayout = true
        return row
    }
}

extension ProjectTagsView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("file")
        let cell = list.makeView(withIdentifier: id, owner: self) as? SearchRow ?? SearchRow()
        cell.identifier = id
        cell.configure(document: files[row])
        return cell
    }
}

private final class TagRow: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    let badge = NSTextField(labelWithString: "")
    private let hashLabel = NSTextField(labelWithString: "#")

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [hashLabel, label, badge] { addSubview(view) }
        hashLabel.font = .systemFont(ofSize: 14, weight: .medium)
        hashLabel.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.textColor = .secondaryLabelColor
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 5
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let y = floor(bounds.midY) - 8
        let width = max(22, badge.intrinsicContentSize.width + 7)
        badge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        badge.frame = NSRect(x: bounds.width - width - 3, y: y, width: width, height: 15)
        hashLabel.frame = NSRect(x: 0, y: y - 1, width: 16, height: 19)
        label.frame = NSRect(x: 18, y: y, width: max(0, badge.frame.minX - 23), height: 17)
    }
}
