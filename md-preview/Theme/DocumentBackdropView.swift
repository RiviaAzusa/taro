//
//  DocumentBackdropView.swift
//  md-preview
//
//  Native AppKit behind-window glass backdrop installed beneath the document
//  split view when a Liquid Glass or Glass Stage theme is active. Falls back
//  cleanly to an opaque surface in full screen or when Reduce Transparency is
//  enabled, and hides itself completely on solid/textured themes.
//

import AppKit

@MainActor
final class DocumentBackdropView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintView = NSView()
    private var lastSurface = ThemeSurfaceSetting()
    private var lastColors = ThemeColorsSetting()
    private var lastFullScreen = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.autoresizingMask = [.width, .height]
        effectView.frame = bounds
        addSubview(effectView)

        tintView.wantsLayer = true
        tintView.autoresizingMask = [.width, .height]
        tintView.frame = bounds
        addSubview(tintView)

        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(surface: ThemeSurfaceSetting, colors: ThemeColorsSetting, isFullScreen: Bool) {
        lastSurface = surface
        lastColors = colors
        lastFullScreen = isFullScreen
        refresh()
    }

    func refresh() {
        guard lastSurface.usesGlassBackdrop else {
            isHidden = true
            return
        }
        isHidden = false

        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let scheme: ThemeColorScheme = isDark ? .dark : .light
        let baseColor = lastColors.color(.windowBackground, scheme)
            ?? ThemeColorsSetting.defaultColor(.windowBackground, scheme)
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        if lastFullScreen || reduceTransparency {
            effectView.isHidden = true
            tintView.layer?.backgroundColor = baseColor.withAlphaComponent(1).cgColor
            return
        }

        effectView.isHidden = false
        // `.hudWindow` produces a richer smoky dark blur (matching macOS Preview's
        // dark glass canvas), while `.underWindowBackground` keeps light glass airy.
        effectView.material = isDark ? .hudWindow : .underWindowBackground
        effectView.state = .active

        // Glass Stage keeps a slightly clearer backdrop behind the crisp sheet
        // while full-window glass uses the configured opacity for text legibility.
        let opacity = ThemeSurfaceSetting.clampOpacity(lastSurface.glassOpacity)
        tintView.layer?.backgroundColor = baseColor.withAlphaComponent(opacity).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }
}
