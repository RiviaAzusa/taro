//
//  FindBar.swift
//  md-preview
//

import Cocoa

/// Maps toolbar search field command selectors to find bar actions.
enum FindSearchCommand: Equatable {
    case step(backwards: Bool)
    case dismiss

    static func forSelector(_ selector: Selector, modifierFlags: NSEvent.ModifierFlags) -> Self? {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            return .step(backwards: modifierFlags.contains(.shift))
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            return .dismiss
        }
        return nil
    }

    @MainActor
    static func isResponderInFindChrome(
        _ responder: NSResponder?,
        searchField: NSView?,
        overlay: NSView?
    ) -> Bool {
        guard let view = responder as? NSView else { return false }
        if let searchField, view === searchField || view.isDescendant(of: searchField) {
            return true
        }
        if let overlay, view === overlay || view.isDescendant(of: overlay) {
            return true
        }
        return false
    }
}

/// Slim bar shown beneath the toolbar while searching: match count,
/// previous / next chevrons, and a Done button.
final class FindBar: NSView {

    static let preferredHeight: CGFloat = 36

    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    let searchField = NSSearchField()
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onModeChanged: ((SearchMode) -> Void)?

    private let modeLabel = NSTextField(labelWithString: NSLocalizedString("Match:", comment: "Find bar match mode label"))
    private let containsButton = NSButton(
        title: NSLocalizedString("Contains", comment: "Find bar match mode"),
        target: nil,
        action: nil
    )
    private let beginsWithButton = NSButton(
        title: NSLocalizedString("Begins With", comment: "Find bar match mode"),
        target: nil,
        action: nil
    )
    private let modeMenu = NSPopUpButton()
    private let countLabel = NSTextField(labelWithString: "")
    private let navigationControl = NSSegmentedControl()
    private let doneButton = NSButton(
        title: NSLocalizedString("Done", comment: "Find bar close button"),
        target: nil,
        action: nil
    )

    private enum NavigationSegment: Int {
        case previous = 0
        case next = 1
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    func update(matchCount: Int, currentIndex: Int) {
        if matchCount == 0 {
            countLabel.stringValue = NSLocalizedString("Not found", comment: "Find bar empty result")
        } else {
            countLabel.stringValue = String(
                format: NSLocalizedString("%d of %d", comment: "Find bar current and total match count"),
                currentIndex,
                matchCount
            )
        }
        let hasMatches = matchCount > 0
        navigationControl.setEnabled(hasMatches, forSegment: NavigationSegment.previous.rawValue)
        navigationControl.setEnabled(hasMatches, forSegment: NavigationSegment.next.rawValue)
    }

    private func setUp() {
        countLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        configureModeButtons()
        configureNavigationControl()

        modeLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        modeLabel.textColor = .secondaryLabelColor

        doneButton.bezelStyle = .rounded
        doneButton.controlSize = .regular
        doneButton.target = self
        doneButton.action = #selector(doneTapped)
        doneButton.translatesAutoresizingMaskIntoConstraints = false

        searchField.isHidden = true
        searchField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        modeMenu.addItems(withTitles: [containsButton.title, beginsWithButton.title])
        modeMenu.controlSize = .small
        modeMenu.target = self
        modeMenu.action = #selector(menuChanged)
        modeMenu.setAccessibilityLabel(modeLabel.stringValue)
        let leadingStack = NSStackView(views: [searchField, modeLabel, containsButton, beginsWithButton, modeMenu])
        updateWidth()
        leadingStack.orientation = .horizontal
        leadingStack.spacing = 8
        leadingStack.alignment = .centerY
        leadingStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leadingStack)

        let trailingStack = NSStackView(views: [countLabel, navigationControl, doneButton])
        trailingStack.orientation = .horizontal
        trailingStack.spacing = 12
        trailingStack.alignment = .centerY
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingStack)

        // No separator of its own: the bar lives in an overlay container
        // (DocumentWindowController.installFindBar) that draws the bottom
        // NSBox hairline — drawing one here as well doubled the line.

        NSLayoutConstraint.activate([
            leadingStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            leadingStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            trailingStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingStack.trailingAnchor, constant: 8),
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateWidth()
    }

    private func updateWidth() {
        let compact = bounds.width < 560
        modeMenu.isHidden = !compact
        for view in [modeLabel, containsButton, beginsWithButton, doneButton] {
            view.isHidden = compact
        }
    }

    @objc private func menuChanged() {
        selectMode(modeMenu.indexOfSelectedItem == 1 ? .beginsWith : .contains)
    }

    private func configureModeButtons() {
        for button in [containsButton, beginsWithButton] {
            button.bezelStyle = .flexiblePush
            if #unavailable(macOS 26.0) {
                button.bezelStyle = .accessoryBar
            }
            button.controlSize = .small
            button.showsBorderOnlyWhileMouseInside = true
            button.setButtonType(.pushOnPushOff)
            button.setAccessibilitySubrole(.toggle)
            button.target = self
            button.action = #selector(modeButtonTapped(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
        }
        containsButton.state = .on
        beginsWithButton.state = .off
        updateLegacyModeAppearance()
    }

    private func updateLegacyModeAppearance() {
        guard #unavailable(macOS 26.0) else { return }
        // Keep the selected mode visible after the pointer leaves it.
        for button in [containsButton, beginsWithButton] {
            button.showsBorderOnlyWhileMouseInside = button.state != .on
        }
    }

    private func configureNavigationControl() {
        let previousMatch = NSLocalizedString("Previous match", comment: "Find bar navigation button")
        let nextMatch = NSLocalizedString("Next match", comment: "Find bar navigation button")
        let previous = NSImage(systemSymbolName: "chevron.left",
                               accessibilityDescription: previousMatch) ?? NSImage()
        let next = NSImage(systemSymbolName: "chevron.right",
                           accessibilityDescription: nextMatch) ?? NSImage()
        previous.isTemplate = true
        next.isTemplate = true

        navigationControl.segmentStyle = .rounded
        navigationControl.trackingMode = .momentary
        navigationControl.segmentCount = 2
        navigationControl.setImage(previous, forSegment: NavigationSegment.previous.rawValue)
        navigationControl.setImage(next, forSegment: NavigationSegment.next.rawValue)
        navigationControl.setToolTip(previousMatch, forSegment: NavigationSegment.previous.rawValue)
        navigationControl.setToolTip(nextMatch, forSegment: NavigationSegment.next.rawValue)
        navigationControl.setImageScaling(.scaleProportionallyDown,
                                          forSegment: NavigationSegment.previous.rawValue)
        navigationControl.setImageScaling(.scaleProportionallyDown,
                                          forSegment: NavigationSegment.next.rawValue)
        navigationControl.target = self
        navigationControl.action = #selector(navigationTapped(_:))
        navigationControl.translatesAutoresizingMaskIntoConstraints = false
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.preferredHeight)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    @objc private func navigationTapped(_ sender: NSSegmentedControl) {
        switch NavigationSegment(rawValue: sender.selectedSegment) {
        case .previous: onPrevious?()
        case .next: onNext?()
        case .none: break
        }
    }

    @objc private func doneTapped() { onDone?() }

    @objc private func modeButtonTapped(_ sender: NSButton) {
        let mode: SearchMode = sender === beginsWithButton ? .beginsWith : .contains
        if #available(macOS 26.0, *) {
            guard containsButton.state != (mode == .contains ? .on : .off) else { return }
        }
        selectMode(mode)
    }

    private func selectMode(_ mode: SearchMode) {
        modeMenu.selectItem(at: mode == .beginsWith ? 1 : 0)
        containsButton.state = mode == .contains ? .on : .off
        beginsWithButton.state = mode == .beginsWith ? .on : .off
        updateLegacyModeAppearance()
        onModeChanged?(mode)
    }
}
