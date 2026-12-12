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

    func beginRenaming(_ url: URL, delegate: NSTextFieldDelegate) -> Bool {
        label.isBezeled = true
        label.bezelStyle = .squareBezel
        label.drawsBackground = true
        label.backgroundColor = .textBackgroundColor
        label.textColor = .controlTextColor
        label.isEditable = true
        label.isSelectable = true
        label.delegate = delegate
        label.invalidateIntrinsicContentSize()
        layoutSubtreeIfNeeded()
        guard window?.makeFirstResponder(label) == true, let editor = label.currentEditor() else { return false }
        let stem = url.deletingPathExtension().lastPathComponent
        editor.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
        return true
    }

    static func finishRenaming(_ label: NSTextField) {
        label.delegate = nil
        label.isEditable = false
        label.isSelectable = false
        label.isBezeled = false
        label.isBordered = false
        label.drawsBackground = false
        label.backgroundColor = .clear
        label.textColor = .labelColor
        label.invalidateIntrinsicContentSize()
    }

    static func textColor(selected: Bool, accent: @autoclosure () -> NSColor) -> NSColor {
        if #available(macOS 27.0, *) { return .labelColor }
        return selected ? accent() : .labelColor
    }
}

/// Icon and name, plus a trailing spinner while the file is loading. The
/// name gives up the spinner's width only while it's shown.
final class FileCellView: SidebarLabelCellView {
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
            textField.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor),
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
}
