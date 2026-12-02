//
//  EditorOverlayLayout.swift
//  md-preview
//
//  Positions floating chrome overlays (such as the find bar) over the
//  document canvas without altering the web view's constraints or frame.
//

import Cocoa

@MainActor
enum EditorOverlayLayout {
    /// Pins `overlay` along the top edge of `topAnchorView` above
    /// `referenceView` in `container`'s z-order. Toggling `overlay.isHidden`
    /// never resizes or shifts `topAnchorView`.
    static func pinFindOverlay(
        _ overlay: NSView,
        in container: NSView,
        above referenceView: NSView,
        topAnchorView: NSView
    ) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overlay, positioned: .above, relativeTo: referenceView)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: topAnchorView.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: topAnchorView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: topAnchorView.trailingAnchor),
        ])
    }
}
