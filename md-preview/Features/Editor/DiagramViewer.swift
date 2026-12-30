import AppKit
import UniformTypeIdentifiers
import WebKit

@MainActor
enum DiagramRenderer {
    /// WebKit lays out the SVG's CSS and hands back a vector page, so zooming stays sharp.
    static func image(svg: String, size: CGSize) async throws -> NSImage {
        let configuration = EditorWebConfiguration.make()
        configuration.preferences.inactiveSchedulingPolicy = .none
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        _ = try await web.callAsyncJavaScript("""
            document.body.innerHTML =
                '<style>body { margin: 0 } svg { display: block; background: none !important }</style>' + svg;
            """, arguments: ["svg": svg], in: nil, contentWorld: .page)
        let page = WKPDFConfiguration()
        page.rect = web.bounds
        guard let image = NSImage(data: try await web.pdf(configuration: page)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        image.cacheMode = .never
        return image
    }
}

final class DiagramCard: NSView {
    private let image: NSImage
    private let background: NSColor
    var imageFrame = CGRect.zero { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    init(image: NSImage, background: NSColor) {
        self.image = image
        self.background = background.withAlphaComponent(1)
        super.init(frame: .zero)
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 28
        self.shadow = shadow
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        background.setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        image.draw(in: imageFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        shape.stroke()
    }
}

final class DiagramViewer: NSView {
    var onClose: (() -> Void)?
    let card: DiagramCard
    private let diagram: CGSize
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero
    private var previousSize = CGSize.zero
    private var drag: CGPoint?
    private lazy var close = button("xmark.circle.fill", "Close Preview", #selector(dismiss))
    private let controls = NSVisualEffectView()
    private let percent = NSButton()
    private var hideTask: Task<Void, Never>?

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    init(image: NSImage, background: NSColor) {
        diagram = image.size
        card = DiagramCard(image: image, background: background)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        addSubview(card)
        card.addSubview(close)

        controls.material = .popover
        controls.blendingMode = .withinWindow
        controls.wantsLayer = true
        controls.layer?.cornerRadius = 18
        controls.layer?.masksToBounds = true
        card.addSubview(controls)
        close.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        percent.target = self
        percent.action = #selector(fit)
        percent.isBordered = false
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percent.toolTip = NSLocalizedString("Fit Diagram", comment: "")
        let minus = button("minus", "Zoom Out", #selector(smaller))
        let plus = button("plus", "Zoom In", #selector(larger))
        for (i, item) in [minus, percent, plus].enumerated() {
            controls.addSubview(item)
            item.frame = CGRect(x: [4, 36, 100][i], y: 2, width: i == 1 ? 64 : 32, height: 32)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    private func button(_ name: String, _ label: String, _ action: Selector) -> NSButton {
        let title = NSLocalizedString(label, comment: "")
        let image = NSImage(systemSymbolName: name, accessibilityDescription: title)!
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.toolTip = title
        return button
    }

    override func layout() {
        super.layout()
        guard bounds.size != previousSize else { return }
        previousSize = bounds.size
        let size = CGSize(width: min(1280, bounds.width - 80), height: min(960, bounds.height - 64))
        card.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                            width: max(0, size.width), height: max(0, size.height)).integral
        close.frame = CGRect(x: card.bounds.width - 40, y: 10, width: 30, height: 30)
        controls.frame = CGRect(x: card.bounds.midX - 68, y: card.bounds.height - 48, width: 136, height: 36)
        fit()
    }

    private var fitScale: CGFloat {
        min(2, max(1, card.bounds.width - 48) / diagram.width, max(1, card.bounds.height - 112) / diagram.height)
    }

    @objc private func fit() {
        scale = fitScale
        origin = CGPoint(x: card.bounds.midX - diagram.width * scale / 2, y: card.bounds.midY - diagram.height * scale / 2)
        update()
    }

    private func update() {
        let width = diagram.width * scale, height = diagram.height * scale
        origin.x = min(card.bounds.width - min(40, width), max(min(40, width) - width, origin.x))
        origin.y = min(card.bounds.height - min(40, height), max(min(40, height) - height, origin.y))
        percent.title = scale < 0.01 ? "<1%" : "\(Int((scale * 100).rounded()))%"
        card.imageFrame = CGRect(x: origin.x, y: origin.y, width: width, height: height)
        reveal()
    }

    private func reveal() {
        controls.alphaValue = 1
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, let window,
                  !controls.frame.contains(card.convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return }
            controls.animator().alphaValue = 0
        }
    }

    private func zoom(_ factor: CGFloat, at point: CGPoint) {
        let next = min(8, max(fitScale / 2, scale * factor))
        origin.x = point.x + (origin.x - point.x) * next / scale
        origin.y = point.y + (origin.y - point.y) * next / scale
        scale = next
        update()
    }

    @objc private func smaller() { zoom(0.8, at: CGPoint(x: card.bounds.midX, y: card.bounds.midY)) }
    @objc private func larger() { zoom(1.25, at: CGPoint(x: card.bounds.midX, y: card.bounds.midY)) }
    @objc private func dismiss() { onClose?() }
    override func cancelOperation(_ sender: Any?) { dismiss() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { dismiss() } else { super.keyDown(with: event) }
    }

    override func mouseMoved(with event: NSEvent) { reveal() }
    override func mouseDown(with event: NSEvent) {
        guard card.frame.contains(convert(event.locationInWindow, from: nil)) else { dismiss(); return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { fit(); return }
        drag = convert(event.locationInWindow, from: nil)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = convert(event.locationInWindow, from: nil)
        origin.x += point.x - drag.x
        origin.y += point.y - drag.y
        self.drag = point
        update()
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        NSCursor.arrow.set()
    }

    override func magnify(with event: NSEvent) {
        zoom(1 + event.magnification, at: card.convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            zoom(exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)),
                 at: card.convert(event.locationInWindow, from: nil))
        } else {
            origin.x += event.scrollingDeltaX
            origin.y += event.scrollingDeltaY
            update()
        }
    }
}

@MainActor
final class DiagramMenu: NSObject {
    let menu = NSMenu()
    private var actions = [() -> Void]()

    func add(_ title: String, _ symbol: String, action: @escaping () -> Void) {
        let item = menu.addItem(withTitle: NSLocalizedString(title, comment: ""), action: #selector(invoke), keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.target = self
        item.tag = actions.count
        actions.append(action)
    }

    @objc private func invoke(_ sender: NSMenuItem) { actions[sender.tag]() }
}

final class DiagramFormatPicker: NSPopUpButton {
    private weak var panel: NSSavePanel?

    init(panel: NSSavePanel) {
        self.panel = panel
        super.init(frame: .zero, pullsDown: false)
        addItems(withTitles: ["PNG", "SVG"])
        sizeToFit()
        target = self
        action = #selector(updateFormat)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func updateFormat() {
        guard let panel else { return }
        let type: UTType = indexOfSelectedItem == 1 ? .svg : .png
        let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name + "." + (type.preferredFilenameExtension ?? "png")
    }
}
