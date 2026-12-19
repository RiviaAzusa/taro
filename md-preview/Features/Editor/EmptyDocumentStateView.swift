//
//  EmptyDocumentStateView.swift
//  md-preview
//
//  The page shown when the window keeps its folder but holds no document:
//  the last open file went to the Trash. Quiet, like the empty shelf in
//  Books: an icon, two lines, and a way forward.
//

import Cocoa

final class EmptyDocumentStateView: NSView {
    var onNewDocument: (() -> Void)?
    var onOpenDocument: (() -> Void)?

    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(wrappingLabelWithString: "")
    private let newDocumentButton = NSButton()
    private let openButton = NSButton()

    init() {
        super.init(frame: .zero)
        icon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 52, weight: .light))
        icon.imageScaling = .scaleProportionallyDown

        title.stringValue = NSLocalizedString("No Document Open", comment: "Empty document page title")
        title.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        title.alignment = .center
        title.cell?.usesSingleLineMode = true

        subtitle.stringValue = NSLocalizedString(
            "Select a file from the sidebar, or create a new document.",
            comment: "Empty document page subtitle")
        subtitle.font = NSFont.systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center
        subtitle.maximumNumberOfLines = 2
        subtitle.cell?.wraps = true

        let newDocumentTitle = NSLocalizedString("New Document", comment: "Empty document page button")
        newDocumentButton.title = newDocumentTitle
        newDocumentButton.target = self
        newDocumentButton.action = #selector(newDocument(_:))
        // The default button: Return starts a document from the empty page.
        newDocumentButton.keyEquivalent = "\r"
        newDocumentButton.bezelStyle = .rounded
        newDocumentButton.toolTip = ShortcutStore.shared.toolTip(newDocumentTitle, for: "system.newDocument:")

        openButton.title = NSLocalizedString("Open…", comment: "Empty document page button")
        openButton.target = self
        openButton.action = #selector(openDocument(_:))
        openButton.bezelStyle = .rounded
        openButton.toolTip = ShortcutStore.shared.toolTip(openButton.title, for: "system.openDocument:")

        let buttons = NSStackView(views: [newDocumentButton, openButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.alignment = .centerY

        let text = NSStackView(views: [title, subtitle])
        text.orientation = .vertical
        text.alignment = .centerX
        text.spacing = 6

        let column = NSStackView(views: [icon, text, buttons])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 0
        column.setCustomSpacing(18, after: icon)
        column.setCustomSpacing(28, after: text)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        NSLayoutConstraint.activate([
            text.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            // A little above the middle, where the eye rests on an empty page.
            column.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
        applyTheme()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The text follows the theme's text color and the system appearance;
    /// the page itself is transparent, so the themed window background —
    /// the same one the document is read on — shows through.
    func applyTheme() {
        let scheme: ThemeColorScheme = effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        let text = ThemeColorsSetting.current.color(.textColor, scheme)
        title.textColor = text ?? .labelColor
        subtitle.textColor = text.map { $0.withAlphaComponent(0.6) } ?? .secondaryLabelColor
        icon.contentTintColor = text.map { $0.withAlphaComponent(0.3) } ?? .tertiaryLabelColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }

    @objc private func newDocument(_ sender: Any?) {
        onNewDocument?()
    }

    @objc private func openDocument(_ sender: Any?) {
        onOpenDocument?()
    }
}
