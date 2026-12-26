//
//  ThemePresetCard.swift
//  md-preview
//
//  One card in the theme gallery: "Aa" in the preset's own page color, ink
//  and reading face, with the name below it. Liquid Glass presets use native
//  macOS 26 `.glassEffect` (or `.ultraThinMaterial` on macOS 15) with pure
//  neutral tinting — no synthetic gradients or nested frames.
//

import SwiftUI

struct ThemePresetCard: View {
    let preset: ThemePreset
    let isSelected: Bool
    let action: () -> Void

    /// Fixed so a card reads the same in the popover's grid and wider hosts.
    static let height: CGFloat = 70
    private static let cornerRadius: CGFloat = 16

    var body: some View {
        let page = Self.color(hex: preset.palette.pageBackground)
        let text = Self.color(hex: preset.palette.text)
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)

        return Button(action: action) {
            cardSurface(page: page, text: text, shape: shape)
                .overlay {
                    if isSelected {
                        shape.inset(by: -2).stroke(Color.accentColor, lineWidth: 1.5)
                    } else if !preset.surface.usesGlassBackdrop {
                        shape.stroke(Color.primary.opacity(0.12), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(preset.localizedName))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func cardSurface(page: Color, text: Color, shape: RoundedRectangle) -> some View {
        let content = VStack(spacing: 4) {
            Text(verbatim: "Aa")
                .font(preset.font.font(size: preset.design == .editorial ? 26 : 24))
                .fontWeight(preset.design == .frost || preset.design == .smoke ? .medium : .semibold)
                .foregroundStyle(text)
            Text(preset.localizedName)
                .font(.system(size: 11))
                .foregroundStyle(text.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .contentShape(shape)

        if preset.surface.usesGlassBackdrop {
            let isDark = preset.flavor == .dark
            if #available(macOS 26.0, *) {
                content
                    .background(shape.fill(page.opacity(0.58)))
                    .glassEffect(.regular.interactive(), in: shape)
                    .environment(\.colorScheme, isDark ? .dark : .light)
            } else {
                content
                    .background(
                        ZStack {
                            shape.fill(.ultraThinMaterial)
                            shape.fill(page.opacity(0.68))
                        }
                    )
                    .overlay(
                        shape.stroke(isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                                     lineWidth: 0.5)
                    )
            }
        } else {
            content.background(shape.fill(page))
        }
    }

    /// Palette colours resolved once for the whole gallery.
    private static let resolved: [String: Color] = {
        let hexes = ThemePreset.builtIn.flatMap { preset -> [String] in
            let palettes = [preset.palette, preset.darkPalette].compactMap { $0 }
            return palettes.flatMap { [$0.pageBackground, $0.text] }
        }
        return Dictionary(hexes.map { ($0, parse(hex: $0)) },
                          uniquingKeysWith: { first, _ in first })
    }()

    private static func color(hex: String) -> Color {
        resolved[hex] ?? parse(hex: hex)
    }

    private static func parse(hex: String) -> Color {
        guard let nsColor = ThemeColorsSetting.color(fromHex: hex) else {
            return .primary
        }
        return Color(nsColor: nsColor)
    }
}
