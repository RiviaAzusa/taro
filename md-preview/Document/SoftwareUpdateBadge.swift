import AppKit
import Combine

final class SoftwareUpdateBadge: NSStackView {
    private let coordinator: SoftwareUpdateCoordinator
    private let button = NSButton()
    private let dot = NSView()
    private let popover = NSPopover()
    private var observation: AnyCancellable?
    private var resizeObservation: AnyCancellable?
    private var toastWidth: NSLayoutConstraint?
    private var toastTitle: NSTextField?
    private var fullToastWidth: CGFloat = 0
    private weak var split: NSSplitView?
    private var update: SoftwareUpdateCoordinator.Update?
    private var dismissal: Task<Void, Never>?
    private(set) var toast: NSView?
    var colors = ThemeColorsSetting() {
        didSet { refreshAccent() }
    }

    init(coordinator: SoftwareUpdateCoordinator = .shared) {
        self.coordinator = coordinator
        super.init(frame: .zero)
        orientation = .horizontal
        distribution = .fill
        alignment = .centerY
        spacing = 8
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "arrow.down.to.line", accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePopover)
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        addArrangedSubview(surface(button, radius: 14))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        addSubview(dot)
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            dot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
            dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 2)
        ])
        observation = coordinator.$state.sink { [weak self] state in self?.render(state) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func attach(to view: NSView, split: NSSplitView? = nil) {
        self.split = split
        if let split {
            resizeObservation = NotificationCenter.default.publisher(for: NSSplitView.didResizeSubviewsNotification, object: split)
                .sink { [weak self] _ in self?.fitToast() }
        }
        translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            button.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAccent()
    }

    private func refreshAccent() {
        let scheme: ThemeColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        let accent = colors.color(.linkColor, scheme) ?? .controlAccentColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = accent.cgColor
        }
    }

    private func render(_ state: SoftwareUpdateCoordinator.State) {
        popover.performClose(nil)
        dismissToast()
        guard case let .readyToInstall(next) = state else {
            update = nil
            isHidden = true
            return
        }
        update = next
        button.toolTip = String(format: NSLocalizedString("Taro %@ ready to install", comment: ""), next.version)
        button.setAccessibilityLabel(button.toolTip)
        isHidden = false
        refreshAccent()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            alphaValue = 0
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.2
                animator().alphaValue = 1
            }
        }
        offerToast()
    }

    func offerToast() {
        guard window?.isKeyWindow == true else { return }
        showToast()
    }

    func showToast() {
        guard let update else { return }
        guard coordinator.claimToast(for: update.version) else { return }
        let restart = NSButton(title: NSLocalizedString("Restart", comment: ""), target: self, action: #selector(install))
        restart.controlSize = .small
        restart.bezelStyle = .rounded
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!,
                             target: self, action: #selector(dismissToast))
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.setAccessibilityLabel(NSLocalizedString("Later", comment: ""))
        let label = title(update)
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, restart, close])
        row.spacing = 4
        row.distribution = .fill
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        row.edgeInsets = NSEdgeInsets(top: 5, left: 9, bottom: 5, right: 7)
        let bubble = surface(row, radius: 15)
        addArrangedSubview(bubble)
        toast = bubble
        toastTitle = label
        fullToastWidth = fittingSize.width
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        toastWidth = widthAnchor.constraint(equalToConstant: 0)
        fitToast()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { self?.dismissToast() }
        }
    }

    private func fitToast() {
        guard let toastWidth,
              let label = toastTitle, let update else { return }
        if let split, let sidebar = split.arrangedSubviews.first,
           sidebar.frame.width > 0, !split.isSubviewCollapsed(sidebar) {
            toastWidth.constant = sidebar.frame.width - 24
        } else {
            toastWidth.constant = fullToastWidth
        }
        toastWidth.isActive = true
        label.stringValue = toastWidth.constant < fullToastWidth ? update.version :
            String(format: NSLocalizedString("Taro %@ Ready", comment: ""), update.version)
    }

    @objc func dismissToast() {
        toastWidth?.isActive = false
        toastWidth = nil
        toastTitle = nil
        dismissal?.cancel()
        toast?.removeFromSuperview()
        toast = nil
    }

    @objc private func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else { showPopover() }
    }

    func showPopover() {
        guard let update, let anchor = superview, !popover.isShown else { return }
        dismissToast()
        anchor.layoutSubtreeIfNeeded()
        let controller = NSViewController()
        controller.view = popoverContent(for: update)
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        popover.behavior = .transient
        popover.appearance = effectiveAppearance
        let rect = button.convert(button.bounds, to: anchor)
        popover.show(relativeTo: rect, of: anchor, preferredEdge: .maxY)
    }

    func popoverContent(for update: SoftwareUpdateCoordinator.Update) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 232).isActive = true
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let heading = title(update)
        stack.addArrangedSubview(heading)
        if update.releaseNotesURL != nil {
            let link = NSButton(title: NSLocalizedString("View Release Notes", comment: ""),
                                target: self, action: #selector(openNotes))
            stack.setCustomSpacing(4, after: heading)
            link.font = .systemFont(ofSize: 12)
            link.isBordered = false
            link.contentTintColor = .linkColor
            stack.addArrangedSubview(link)
        }
        let later = NSButton(title: NSLocalizedString("Later", comment: ""), target: popover,
                             action: #selector(NSPopover.performClose(_:)))
        let restart = NSButton(title: NSLocalizedString("Restart and Update", comment: ""),
                               target: self, action: #selector(install))
        later.isBordered = false
        later.contentTintColor = .secondaryLabelColor
        later.widthAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        restart.bezelStyle = .rounded
        restart.bezelColor = .controlAccentColor
        if #available(macOS 26, *) { restart.tintProminence = .primary }
        restart.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), later, restart])
        stack.addArrangedSubview(buttons)
        buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -16).isActive = true
        return stack
    }

    @objc private func openNotes() {
        if let url = update?.releaseNotesURL { NSWorkspace.shared.open(url) }
    }

    @objc private func install() {
        dismissToast()
        popover.performClose(nil)
        update?.installNow()
    }

    private func title(_ update: SoftwareUpdateCoordinator.Update) -> NSTextField {
        let label = NSTextField(labelWithString: String(format: NSLocalizedString("Taro %@ Ready", comment: ""), update.version))
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func surface(_ content: NSView, radius: CGFloat) -> NSView {
        let background: NSView
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.contentView = content
            background = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = radius
            effect.layer?.masksToBounds = true
            effect.layer?.borderWidth = 0.5
            effect.layer?.borderColor = NSColor.separatorColor.cgColor
            effect.addSubview(content)
            background = effect
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])
        return background
    }
}
