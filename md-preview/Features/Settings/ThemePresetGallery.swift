import SwiftUI

struct ThemePresetGallery: View {
    /// Gap between cards.
    var spacing: CGFloat = 10
    /// Inset applied to each card inside its grid cell, so the cards read as
    /// tiles rather than a wall-to-wall grid.
    var cardInset: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var model = SettingsModel.shared

    var body: some View {
        let selected = model.selectedPreset
        let column = GridItem(.flexible(), spacing: spacing)
        LazyVGrid(columns: Array(repeating: column, count: 3), spacing: spacing) {
            ForEach(model.visiblePresets) { preset in
                ThemePresetCard(preset: preset, isSelected: selected == preset) {
                    model.applyThemePreset(preset)
                }
                .padding(.horizontal, cardInset)
                .transition(.asymmetric(
                    insertion: preset.design == .taro && !reduceMotion
                        ? .opacity.animation(.easeOut(duration: 0.22)) : .identity,
                    removal: .identity
                ))
            }
        }
    }
}
