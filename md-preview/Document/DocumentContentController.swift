import AppKit

final class DocumentContentController: NSViewController {
    let split: NSSplitViewController
    let updateBadge = SoftwareUpdateBadge()
    let backdrop = DocumentBackdropView()

    init(split: NSSplitViewController) {
        self.split = split
        super.init(nibName: nil, bundle: nil)
        addChild(split)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.width, .height]
        view.addSubview(backdrop)
        split.view.frame = view.bounds
        split.view.autoresizingMask = [.width, .height]
        view.addSubview(split.view)
        updateBadge.attach(to: view, split: split.splitView)
    }

    func applyBackdrop(surface: ThemeSurfaceSetting, colors: ThemeColorsSetting, isFullScreen: Bool) {
        loadViewIfNeeded()
        updateBadge.colors = colors
        backdrop.apply(surface: surface, colors: colors, isFullScreen: isFullScreen)
    }
}

/// The split items stay attached to the window while their children change.
final class DocumentPaneHost: NSViewController {
    private weak var current: NSViewController?

    override func loadView() {
        view = NSView()
    }

    func show(_ controller: NSViewController) {
        if let previous = current {
            previous.view.removeFromSuperview()
            previous.removeFromParent()
        }
        current = controller
        install(controller)
    }

    // Keep WebKit attached to its window and undo manager while browsing files.
    func showPreview(_ controller: NSViewController) {
        current?.view.isHidden = true
        install(controller)
    }

    func dismissPreview(_ controller: NSViewController) {
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        current?.view.isHidden = false
    }

    private func install(_ controller: NSViewController) {
        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.width, .height]
        view.addSubview(controller.view)
    }
}
