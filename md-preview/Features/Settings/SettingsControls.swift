//
//  SettingsControls.swift
//  md-preview
//

import SwiftUI

// MARK: - Text size

/// Three "Aa" samples drawn at the sizes they select.
///
/// Hand-built rather than a segmented `Picker` for two reasons: the segmented
/// style renders every item in the control's own font, which flattens the size
/// ramp that makes this control readable at a glance, and its optional-tag
/// matching selects the wrong segment. Nothing is highlighted when the stored
/// zoom sits between the stops.
struct TextSizePicker: View {
    @Binding var selection: TextSizeSetting?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TextSizeSetting.allCases, id: \.self) { size in
                Button {
                    selection = size
                } label: {
                    Text(verbatim: "Aa")
                        .font(.system(size: size.sampleFontSize))
                        .frame(width: 36, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(selection == size
                                      ? Color.primary.opacity(0.1)
                                      : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(size.title)
                .accessibilityAddTraits(selection == size ? [.isSelected] : [])
            }
        }
    }
}

// MARK: - Appearance titles

extension AppearanceMode {
    var settingsTitle: String {
        switch self {
        case .automatic: return L("Automatic")
        case .light: return L("Light")
        case .dark: return L("Dark")
        }
    }
}
