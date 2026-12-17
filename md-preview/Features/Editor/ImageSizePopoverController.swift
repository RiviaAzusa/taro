import Cocoa

@MainActor
final class ImageSizePopoverController: NSObject, NSPopoverDelegate, NSTextFieldDelegate {
    private let popover = NSPopover()
    let widthField = NSTextField(string: "")
    let resetButton = NSButton(title: "", target: nil, action: nil)
    let applyButton = NSButton(title: NSLocalizedString("Apply", comment: "Image size action"), target: nil, action: nil)
    private let originalWidthLabel = NSTextField(labelWithString: "")

    var onApply: ((Int?) -> Void)?
    var onClose: (() -> Void)?

    init(width: Int?, naturalWidth: Int) {
        super.init()
        popover.behavior = .transient
        popover.delegate = self

        let widthTitle = NSLocalizedString("Image Width", comment: "Image size field")
        let widthLabel = NSTextField(labelWithString: widthTitle)
        widthField.setAccessibilityLabel(widthTitle)
        widthField.placeholderString = "1–10000"
        widthField.alignment = .right
        widthField.delegate = self
        let initialWidth = width ?? naturalWidth
        if (1...10000).contains(initialWidth) { widthField.stringValue = String(initialWidth) }
        widthField.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let fieldRow = NSStackView(views: [widthLabel, widthField, NSTextField(labelWithString: "px")])
        fieldRow.spacing = 8

        resetButton.title = NSLocalizedString("Reset to Original", comment: "Clear the authored image size")
        resetButton.bezelStyle = .rounded
        resetButton.target = self
        resetButton.action = #selector(reset)
        if naturalWidth > 0 {
            let format = NSLocalizedString("Original width: %lld px", comment: "Natural image width")
            originalWidthLabel.stringValue = String.localizedStringWithFormat(format, Int64(naturalWidth))
        }
        originalWidthLabel.isHidden = naturalWidth <= 0
        originalWidthLabel.textColor = .secondaryLabelColor
        originalWidthLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let cancelButton = NSButton(title: NSLocalizedString("Cancel", comment: "Image size action"),
                                    target: self, action: #selector(close))
        cancelButton.keyEquivalent = "\u{1b}"
        applyButton.bezelStyle = .rounded
        applyButton.target = self
        applyButton.action = #selector(apply)
        applyButton.keyEquivalent = "\r"
        applyButton.isEnabled = enteredWidth != nil
        let buttons = NSStackView(views: [cancelButton, applyButton])
        buttons.spacing = 8

        let stack = NSStackView(views: [fieldRow, resetButton, originalWidthLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(14, after: fieldRow)
        stack.setCustomSpacing(14, after: originalWidthLabel.isHidden ? resetButton : originalWidthLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
        let controller = NSViewController()
        controller.view = content
        popover.contentViewController = controller
        popover.contentSize = content.fittingSize
    }

    func show(relativeTo rect: NSRect, of view: NSView) {
        popover.appearance = view.effectiveAppearance
        popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    @objc func close() {
        popover.close()
    }

    private var enteredWidth: Int? {
        let text = widthField.currentEditor()?.string ?? widthField.stringValue
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.allSatisfy({ (48...57).contains($0) }),
              let width = Int(trimmed), (1...10000).contains(width) else { return nil }
        return width
    }

    @objc private func apply() {
        guard let width = enteredWidth else { return }
        submit(width)
    }

    @objc private func reset() {
        submit(nil)
    }

    private func submit(_ width: Int?) {
        let onApply = onApply
        close()
        onApply?(width)
    }

    func controlTextDidChange(_ notification: Notification) {
        applyButton.isEnabled = enteredWidth != nil
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            apply()
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }

    func popoverDidShow(_ notification: Notification) {
        widthField.selectText(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        onClose?()
    }
}
