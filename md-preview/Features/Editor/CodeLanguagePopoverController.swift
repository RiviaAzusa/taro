import Cocoa

nonisolated struct CodeLanguageChoice: Equatable {
    let value: String
    let title: String
}

nonisolated enum CodeLanguageCatalog {
    static let all: [CodeLanguageChoice] = [
        CodeLanguageChoice(value: "", title: NSLocalizedString("Plain Text", comment: "Code language without syntax highlighting")),
        CodeLanguageChoice(value: "bash", title: "bash"),
        CodeLanguageChoice(value: "c", title: "c"),
        CodeLanguageChoice(value: "cpp", title: "cpp"),
        CodeLanguageChoice(value: "csharp", title: "csharp"),
        CodeLanguageChoice(value: "css", title: "css"),
        CodeLanguageChoice(value: "diff", title: "diff"),
        CodeLanguageChoice(value: "go", title: "go"),
        CodeLanguageChoice(value: "graphql", title: "graphql"),
        CodeLanguageChoice(value: "html", title: "html"),
        CodeLanguageChoice(value: "xml", title: "xml"),
        CodeLanguageChoice(value: "ini", title: "ini"),
        CodeLanguageChoice(value: "java", title: "java"),
        CodeLanguageChoice(value: "javascript", title: "javascript"),
        CodeLanguageChoice(value: "json", title: "json"),
        CodeLanguageChoice(value: "kotlin", title: "kotlin"),
        CodeLanguageChoice(value: "less", title: "less"),
        CodeLanguageChoice(value: "lua", title: "lua"),
        CodeLanguageChoice(value: "makefile", title: "makefile"),
        CodeLanguageChoice(value: "markdown", title: "markdown"),
        CodeLanguageChoice(value: "objectivec", title: "objectivec"),
        CodeLanguageChoice(value: "perl", title: "perl"),
        CodeLanguageChoice(value: "php", title: "php"),
        CodeLanguageChoice(value: "python", title: "python"),
        CodeLanguageChoice(value: "r", title: "r"),
        CodeLanguageChoice(value: "ruby", title: "ruby"),
        CodeLanguageChoice(value: "rust", title: "rust"),
        CodeLanguageChoice(value: "scss", title: "scss"),
        CodeLanguageChoice(value: "shell", title: "shell"),
        CodeLanguageChoice(value: "sql", title: "sql"),
        CodeLanguageChoice(value: "swift", title: "swift"),
        CodeLanguageChoice(value: "typescript", title: "typescript"),
        CodeLanguageChoice(value: "vbnet", title: "vbnet"),
        CodeLanguageChoice(value: "wasm", title: "wasm"),
        CodeLanguageChoice(value: "yaml", title: "yaml"),
    ]

    static func choices(matching searchText: String) -> [CodeLanguageChoice] {
        let query = normalized(searchText)
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.value.localizedCaseInsensitiveContains(query)
                || $0.title.localizedCaseInsensitiveContains(query)
        }
    }

    static func row(forLanguage language: String, in choices: [CodeLanguageChoice]) -> Int? {
        choices.firstIndex { $0.value.caseInsensitiveCompare(language) == .orderedSame }
    }

    /// Arrow keys make an explicit list choice. Otherwise Return accepts the
    /// trimmed field text, including language identifiers unknown to lowlight.
    static func confirmedLanguage(
        searchText: String,
        explicitlySelected: String?,
        fallbackLanguage: String = "",
    ) -> String {
        if let explicitlySelected { return explicitlySelected }
        let search = normalized(searchText)
        return search.isEmpty ? fallbackLanguage : search
    }

    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class CodeLanguagePopoverController: NSObject, NSPopoverDelegate, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let popover = NSPopover()
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private var choices: [CodeLanguageChoice] = []
    private var hasExplicitSelection = false
    private var fallbackLanguage = ""

    var onSelect: ((String) -> Void)?
    var onClose: (() -> Void)?

    override init() {
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 280, height: 360)

        let content = NSView(frame: NSRect(origin: .zero, size: popover.contentSize))
        searchField.placeholderString = NSLocalizedString("Search or type language…", comment: "Code language search placeholder")
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(searchField)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Language"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.backgroundColor = .clear
        tableView.style = .plain

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
        ])
        popover.contentViewController = NSViewController()
        popover.contentViewController?.view = content
    }

    func show(relativeTo rect: NSRect, of view: NSView, language: String) {
        popover.appearance = view.effectiveAppearance
        fallbackLanguage = language
        searchField.stringValue = ""
        reloadChoices(selectionLanguage: language)
        popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.popover.isShown else { return }
            self.popover.contentViewController?.view.window?.makeFirstResponder(self.searchField)
            self.searchField.selectText(nil)
        }
    }

    func close() {
        popover.close()
    }

    private func reloadChoices(selectionLanguage: String? = nil) {
        choices = CodeLanguageCatalog.choices(matching: searchField.stringValue)
        hasExplicitSelection = false
        tableView.reloadData()
        guard let selectionLanguage,
              let row = CodeLanguageCatalog.row(forLanguage: selectionLanguage, in: choices) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    private func moveSelection(by offset: Int) {
        guard !choices.isEmpty else { return }
        let current = tableView.selectedRow
        let next = current < 0 ? (offset > 0 ? 0 : choices.count - 1)
            : min(max(current + offset, 0), choices.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
        hasExplicitSelection = true
    }

    private func confirmSearch() {
        let selected = hasExplicitSelection && choices.indices.contains(tableView.selectedRow)
            ? choices[tableView.selectedRow].value
            : nil
        apply(CodeLanguageCatalog.confirmedLanguage(
            searchText: searchField.stringValue,
            explicitlySelected: selected,
            fallbackLanguage: fallbackLanguage,
        ))
    }

    private func apply(_ language: String) {
        let onSelect = onSelect
        close()
        onSelect?(language)
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard choices.indices.contains(row) else { return }
        apply(choices[row].value)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === searchField else { return }
        reloadChoices()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            confirmSearch()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }

    func popoverDidClose(_ notification: Notification) {
        onClose?()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        choices.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard choices.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("CodeLanguageRow")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
                label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        let choice = choices[row]
        cell.textField?.stringValue = choice.title
        cell.textField?.font = .systemFont(ofSize: 13)
        cell.textField?.textColor = choice.value.isEmpty ? .secondaryLabelColor : .labelColor
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        CodeLanguageRowView()
    }
}

@MainActor
private final class CodeLanguageRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    override var isEmphasized: Bool {
        get { true }
        set { }
    }
}
