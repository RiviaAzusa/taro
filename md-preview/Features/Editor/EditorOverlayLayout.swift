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
    private let blur = CIFilter.gaussianBlur()
    private var tint = NSColor.clear

    var scrolled = false {
        didSet {
            if scrolled != oldValue { updateTint() }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        blur.radius = 6
        wantsLayer = true
        // Background filters otherwise sample and paint outside the toolbar.
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(background: NSColor, reduceTransparency: Bool) {
        backgroundFilters = reduceTransparency ? [] : [blur]
        tint = background.withAlphaComponent(reduceTransparency ? 1 : 0.22)
        updateTint()
    }

    private func updateTint() {
        layer?.backgroundColor = scrolled || backgroundFilters.isEmpty ? tint.cgColor : nil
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
