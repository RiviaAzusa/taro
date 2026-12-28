//
//  EditorOverlayLayout.swift
//  md-preview
//
//  Positions floating chrome overlays (such as the find bar) over the
//  document canvas without altering the web view's constraints or frame.
//

import Cocoa
import CoreImage.CIFilterBuiltins

final class EditorToolbarBackdrop: NSView {
    private static let fadeHeight: CGFloat = 18
    private var tint = NSColor.clear
    private var reduceTransparency = false
    private var maskRect = CGRect.zero

    var scrolled = false {
        didSet {
            if scrolled != oldValue { updateTint() }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    override func makeBackingLayer() -> CALayer {
        let gradient = CAGradientLayer()
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        return gradient
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(background: NSColor, reduceTransparency: Bool) {
        self.reduceTransparency = reduceTransparency
        tint = background.withAlphaComponent(reduceTransparency ? 1 : 0.58)
        updateBlur()
        updateTint()
    }

    func updateBlur() {
        // The split pane has its own horizontal origin. Span the window
        // from x = 0 and let the backdrop layer clip to the editor.
        var rect = reduceTransparency ? .zero : convert(bounds, to: nil)
        rect.size.width = rect.maxX
        rect.origin.x = 0
        guard rect != maskRect else { return }
        maskRect = rect
        guard !rect.isEmpty else {
            backgroundFilters = []
            return
        }

        let fade = min(Self.fadeHeight, rect.height)
        (layer as? CAGradientLayer)?.endPoint = CGPoint(x: 0.5, y: fade / rect.height)
        let gradient = CIFilter.smoothLinearGradient()
        gradient.point0 = CGPoint(x: 0, y: rect.minY)
        gradient.point1 = CGPoint(x: 0, y: rect.minY + fade)
        gradient.color0 = .black
        gradient.color1 = .white
        let blur = CIFilter.maskedVariableBlur()
        blur.radius = 9
        blur.mask = gradient.outputImage?.cropped(to: rect)
        backgroundFilters = [blur]
    }

    private func updateTint() {
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.backgroundColor = reduceTransparency ? tint.cgColor : nil
        gradient.colors = scrolled && !reduceTransparency
            ? [tint.withAlphaComponent(0).cgColor, tint.cgColor] : nil
    }

    static func beginDrag(in window: NSWindow, with event: NSEvent) -> Bool {
        let point = event.locationInWindow
        guard event.clickCount == 1, window.isMovable, window.attachedSheet == nil,
              !window.styleMask.contains(.fullScreen),
              event.modifierFlags.intersection([.control, .command]).isEmpty,
              point.y >= window.contentLayoutRect.maxY,
              let content = window.contentView,
              content.hitTest(point) is EditorToolbarBackdrop,
              let frame = content.superview, let target = frame.hitTest(point), target !== frame else { return false }

        // The native toolbar sits above the canvas. A search field or tab may
        // contain a draggable subview even though the control owns the click.
        var view: NSView? = target
        while let current = view {
            guard current.mouseDownCanMoveWindow else { return false }
            if #available(macOS 26.0, *), current is NSGlassEffectView { return false }
            view = current.superview
        }
        window.performDrag(with: event)
        return true
    }
}

@MainActor
enum EditorOverlayLayout {
    @discardableResult
    static func installCanvas(_ canvas: NSView, in container: NSView) -> EditorToolbarBackdrop {
        canvas.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(canvas)
        let backdrop = EditorToolbarBackdrop(frame: .zero)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(backdrop)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: container.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: container.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return backdrop
    }

    /// Keep search controls below the toolbar and tab strip without resizing the canvas.
    static func pinFindOverlay(
        _ overlay: NSView,
        in container: NSView,
        above referenceView: NSView,
        topAnchorView: NSView
    ) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overlay, positioned: .above, relativeTo: referenceView)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: topAnchorView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: topAnchorView.trailingAnchor),
        ])
    }
}
