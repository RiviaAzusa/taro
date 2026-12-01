import Foundation
import Security

nonisolated enum AppearanceMode: String, CaseIterable, Codable, Sendable {
    case automatic
    case light
    case dark

    static let defaultsKey = "MarkdownPreview.appearance"
    static let defaultMode: Self = .automatic

    static var current: Self {
        get { read(from: defaults) }
        set { write(newValue, to: defaults) }
    }

    // Signed builds share settings across Debug and Release. Unsigned builds
    // use their own defaults domain, since they have no App Group entitlement.
    static let settingsGroupIdentifier: String? = {
        guard let identifier = Bundle.main.object(
            forInfoDictionaryKey: "MarkdownPreviewAppGroupIdentifier"
        ) as? String,
              let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(
                task, "com.apple.security.application-groups" as CFString, nil
              ) as? [String],
              groups.contains(identifier) else { return nil }
        return identifier
    }()

    // UserDefaults is thread-safe but does not conform to Sendable.
    nonisolated(unsafe) private static let groupDefaults = settingsGroupIdentifier.flatMap {
        UserDefaults(suiteName: $0)
    }

    static var defaults: UserDefaults { groupDefaults ?? .standard }

    static func read(from defaults: UserDefaults?) -> Self {
        guard let rawValue = defaults?.string(forKey: defaultsKey),
              let mode = Self(rawValue: rawValue) else { return defaultMode }
        return mode
    }

    static func write(_ mode: Self, to defaults: UserDefaults?) {
        // Automatic is an explicit choice, not an unmigrated preference.
        // Removing it lets the next launch resurrect a legacy Light/Dark value.
        defaults?.set(mode.rawValue, forKey: defaultsKey)
    }

    @discardableResult
    static func migrateLegacyValue(
        from legacyDefaults: UserDefaults = .standard,
        to sharedDefaults: UserDefaults? = groupDefaults
    ) -> Self {
        if let rawValue = sharedDefaults?.string(forKey: defaultsKey),
           let sharedMode = Self(rawValue: rawValue) {
            return sharedMode
        }

        let legacyMode = read(from: legacyDefaults)
        write(legacyMode, to: sharedDefaults)
        return legacyMode
    }
}
