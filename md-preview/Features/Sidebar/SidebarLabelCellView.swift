import AppKit

/// Sidebar row cell whose label keeps its own weight and color when the
/// row is selected. macOS 27 sets the selected source-list row's
/// `textField` in semibold, so there the label stays out of that outlet
/// and the selected row keeps the plain label color. Earlier releases
/// keep the outlet and the theme accent. Shared with ProjectNavigatorView.
class SidebarLabelCellView: NSTableCellView {
    let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        if #unavailable(macOS 27.0) {
            textField = label
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func textColor(selected: Bool, accent: @autoclosure () -> NSColor) -> NSColor {
        if #available(macOS 27.0, *) { return .labelColor }
        return selected ? accent() : .labelColor
    }
}

private final class FileNameCell: NSTextFieldCell {
    // AppKit uses the selection frame on entry and the drawing rect on resize.
    private func editorFrame(_ rect: NSRect) -> NSRect {
        rect.insetBy(dx: min(5, rect.width / 2), dy: 3)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor: NSText,
                         delegate: Any?, start: Int, length: Int) {
        super.select(withFrame: editorFrame(rect), in: controlView, editor: editor,
                     delegate: delegate, start: start, length: length)
    }

    override func drawingRect(forBounds bounds: NSRect) -> NSRect {
        let rect = super.drawingRect(forBounds: bounds)
        return isEditable ? editorFrame(rect) : rect
    }
}

/// Icon and name, plus a trailing spinner while the file is loading. The
/// name gives up the spinner's width only while it's shown.
final class FileCellView: SidebarLabelCellView, NSTextFieldDelegate {
    private lazy var renameHeight = label.heightAnchor.constraint(equalTo: heightAnchor, constant: -4)
    private weak var renameOutline: NSOutlineView?
    private var onRenameEnd: ((NSTextField, Bool) -> Void)?
    var validateName: ((String) -> String?)?
    private var errorPopover: NSPopover?
    private var restoreEditor: (() -> Void)?

    private let spinner = NSProgressIndicator()
    private var nameTrailingToCell: NSLayoutConstraint!
    private var nameTrailingToSpinner: NSLayoutConstraint!

    var isLoading = false {
        didSet {
            guard isLoading != oldValue else { return }
            if isLoading {
                nameTrailingToCell.isActive = false
                nameTrailingToSpinner.isActive = true
                spinner.startAnimation(nil)
            } else {
                nameTrailingToSpinner.isActive = false
                nameTrailingToCell.isActive = true
                spinner.stopAnimation(nil)
            }
        }
    }

    override init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(identifier: identifier)

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        addSubview(imageView)
        self.imageView = imageView

        let textField = label
        let name = FileNameCell(textCell: "")
        name.font = textField.font
        name.isBezeled = false
        name.isBordered = false
        name.drawsBackground = false
        name.isEditable = false
        name.isSelectable = false
        textField.cell = name
        textField.lineBreakMode = .byTruncatingTail
        textField.cell?.usesSingleLineMode = true
        textField.maximumNumberOfLines = 1

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityLabel(NSLocalizedString("Loading…", comment: "Project navigator spinner while a file loads"))
        addSubview(spinner)

        nameTrailingToCell = textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        nameTrailingToSpinner = textField.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -4)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 16),
            imageView.heightAnchor.constraint(equalToConstant: 16),
            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
            textField.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -4),
            nameTrailingToCell,
            spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func beginRenaming(_ url: URL, in outline: NSOutlineView, completion: @escaping (NSTextField, Bool) -> Void) {
        renameOutline = outline
        onRenameEnd = completion
        label.focusRingType = .none
        label.isBezeled = false
        label.isBordered = false
        label.isEditable = true
        label.isSelectable = true
        label.textColor = .controlTextColor
        label.delegate = self
        label.wantsLayer = true
        label.layer?.borderWidth = 1
        label.layer?.cornerRadius = 3
        updateRenameColors()
        renameHeight.isActive = true
        layoutSubtreeIfNeeded()
        guard window?.makeFirstResponder(label) == true, let editor = label.currentEditor() as? NSTextView else {
            finishRenaming(commit: false, restoreFocus: false)
            return
        }

        // AppKit shares the field editor with other controls in the window.
        let background = editor.backgroundColor
        let draws = editor.drawsBackground
        restoreEditor = { [weak editor] in
            editor?.backgroundColor = background
            editor?.drawsBackground = draws
        }
        editor.drawsBackground = true
        editor.backgroundColor = .textBackgroundColor
        let stem = url.deletingPathExtension().lastPathComponent
        editor.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if onRenameEnd != nil { updateRenameColors() }
    }

    private func updateRenameColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            label.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            label.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    func control(_ control: NSControl, textShouldEndEditing editor: NSText) -> Bool {
        guard let message = validateName?(editor.string) else { return true }
        let stem = (editor.string as NSString).deletingPathExtension
        editor.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
        let hint = NSTextField(labelWithString: message)
        hint.sizeToFit()
        hint.frame.origin = NSPoint(x: 10, y: 6)
        let content = NSViewController()
        content.view = NSView(frame: hint.frame.insetBy(dx: -10, dy: -6))
        content.view.addSubview(hint)
        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.contentViewController = content
        popover.animates = false
        errorPopover?.close()
        errorPopover = popover
        popover.show(relativeTo: label.bounds, of: label, preferredEdge: .maxY)
        return false
    }

    func controlTextDidChange(_ notification: Notification) {
        errorPopover?.close()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        let movement = notification.userInfo?[NSText.movementUserInfoKey] as? Int
        finishRenaming(commit: true, restoreFocus: movement == NSTextMovement.return.rawValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(cancelOperation(_:)) else { return false }
        label.abortEditing()
        finishRenaming(commit: false, restoreFocus: true)
        return true
    }

    private func finishRenaming(commit: Bool, restoreFocus: Bool) {
        guard let completion = onRenameEnd else { return }
        let outline = renameOutline
        errorPopover?.close()
        errorPopover = nil
        validateName = nil
        onRenameEnd = nil
        renameOutline = nil
        restoreEditor?()
        restoreEditor = nil
        label.delegate = nil
        label.isEditable = false
        label.isSelectable = false
        label.layer?.borderWidth = 0
        label.layer?.borderColor = nil
        label.layer?.backgroundColor = nil
        label.layer?.cornerRadius = 0
        label.focusRingType = .default
        label.textColor = .labelColor
        renameHeight.isActive = false
        completion(label, commit)
        if restoreFocus, let outline, let window = outline.window, window.attachedSheet == nil {
            window.makeFirstResponder(outline)
        }
    }
}
