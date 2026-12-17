//
//  TextSizeSetting.swift
//  md-preview
//
//  Preferred size for rendered Markdown.
//
import CoreGraphics
import Foundation

enum TextSizeSetting: CaseIterable, Equatable {
    case small
    case medium
    case large

    static let defaultsKey = "MarkdownPreview.pageZoom"

    private static let zoomRange: ClosedRange<CGFloat> = 0.5...3
    static let zoomSteps: [CGFloat] = [0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    static func zoomStepIndex(for zoom: CGFloat) -> Int {
        zoomSteps.indices.min { abs(zoomSteps[$0] - zoom) < abs(zoomSteps[$1] - zoom) } ?? 0
    }

    static func nextZoomStep(from zoom: CGFloat, increasing: Bool) -> CGFloat {
        if increasing { return zoomSteps.first { $0 > zoom + 0.001 } ?? zoomRange.upperBound }
        return zoomSteps.last { $0 < zoom - 0.001 } ?? zoomRange.lowerBound
    }

    var zoom: CGFloat {
        switch self {
        case .small: return 0.9
        case .medium: return 1.0
        case .large: return 1.25
        }
    }

    /// Relative size for the "Aa" sample shown in the Settings picker.
    var sampleFontSize: CGFloat {
        switch self {
        case .small: return 10
        case .medium: return 12
        case .large: return 15
        }
    }

    var title: String {
        switch self {
        case .small: return NSLocalizedString("Small", comment: "Text size")
        case .medium: return NSLocalizedString("Medium", comment: "Text size")
        case .large: return NSLocalizedString("Large", comment: "Text size")
        }
    }

    static var currentZoom: CGFloat {
        currentZoom(from: .standard)
    }

    static func currentZoom(from defaults: UserDefaults) -> CGFloat {
        guard let stored = defaults.object(forKey: defaultsKey) as? NSNumber else {
            return 1.0
        }
        let value = CGFloat(truncating: stored)
        return value.isFinite ? min(max(value, zoomRange.lowerBound), zoomRange.upperBound) : 1
    }

    /// The stop matching the stored zoom, or `nil` when the reader has zoomed
    /// to a size that isn't one of them. Settings shows no selection in that
    /// case rather than claiming a stop the document isn't actually at.
    static var current: TextSizeSetting? {
        read(from: .standard)
    }

    static func read(from defaults: UserDefaults) -> TextSizeSetting? {
        let zoom = currentZoom(from: defaults)
        return allCases.first { abs($0.zoom - zoom) <= 0.001 }
    }

    static func store(_ setting: TextSizeSetting, in defaults: UserDefaults) {
        storeZoom(setting.zoom, in: defaults)
    }

    static func storeZoom(_ zoom: CGFloat, in defaults: UserDefaults = .standard) {
        if abs(zoom - 1) <= 0.001 {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(Double(zoom), forKey: defaultsKey)
        }
    }
}
