import Cocoa

@MainActor
final class MermaidEditorSheetController: NSObject {
    let window: NSWindow
    let textView: NSTextView
    let cancelButton = NSButton(title: NSLocalizedString("Cancel", comment: "Cancel editing"), target: nil, action: nil)
    let applyButton = NSButton(title: NSLocalizedString("Apply", comment: "Apply Mermaid changes"), target: nil, action: nil)

    private let originalSource: String
    var onClose: ((String?) -> Void)?

    init(source: String) {
        originalSource = source
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSTextView.scrollableTextView()
        textView = scrollView.documentView as! NSTextView
        super.init()

        window.title = NSLocalizedString("Edit Mermaid Diagram", comment: "Mermaid editor sheet title")
        window.contentMinSize = NSSize(width: 340, height: 220)
        window.isReleasedWhenClosed = false
        textView.string = source
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.allowsUndo = true
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.setAccessibilityLabel(NSLocalizedString("Mermaid Source", comment: "Mermaid source text field"))
        window.initialFirstResponder = textView
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true

        cancelButton.target = self
        cancelButton.action = #selector(cancel(_:))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.keyEquivalentModifierMask = []
        applyButton.target = self
        applyButton.action = #selector(apply(_:))
        window.defaultButtonCell = applyButton.cell as? NSButtonCell
        applyButton.keyEquivalent = "\r"
        applyButton.keyEquivalentModifierMask = .command

        let buttons = NSStackView(views: [cancelButton, applyButton])
        buttons.spacing = 8
        let content = NSView()
        window.contentView = content
        for child in [scrollView, buttons] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -16),
            buttons.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
    }

    func show(for parent: NSWindow) {
        parent.beginSheet(window) { [weak self] response in
            self?.complete(response)
        }
    }

    @objc func cancel(_ sender: Any?) { end(.cancel) }

    @objc private func apply(_ sender: Any?) { end(.OK) }

    private func end(_ response: NSApplication.ModalResponse) {
        if let parent = window.sheetParent {
            parent.endSheet(window, returnCode: response)
        } else {
            complete(response)
        }
    }

    private func complete(_ response: NSApplication.ModalResponse) {
        let completion = onClose
        onClose = nil
        let source = textView.string
        completion?(response == .OK && !source.utf8.elementsEqual(originalSource.utf8) ? source : nil)
    }
}
