import Foundation

nonisolated enum OpeningModeSetting {
    static let defaultsKey = "MarkdownPreview.defaultOpeningMode"
    static let favoriteModesKey = "MarkdownPreview.favoriteFolderOpeningModes"
    static let defaultMode: EditorMode = .readonly

    static func read(from defaults: UserDefaults) -> EditorMode {
        defaults.string(forKey: defaultsKey).flatMap(EditorMode.init(rawValue:)) ?? defaultMode
    }

    static func write(_ mode: EditorMode, to defaults: UserDefaults) {
        if mode == defaultMode {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(mode.rawValue, forKey: defaultsKey)
        }
    }

    static func readFavoriteModes(from defaults: UserDefaults) -> [String: EditorMode] {
        (defaults.dictionary(forKey: favoriteModesKey) ?? [:]).compactMapValues {
            ($0 as? String).flatMap(EditorMode.init(rawValue:))
        }
    }

    static func writeFavoriteModes(_ modes: [String: EditorMode], to defaults: UserDefaults) {
        if modes.isEmpty {
            defaults.removeObject(forKey: favoriteModesKey)
        } else {
            defaults.set(modes.mapValues(\.rawValue), forKey: favoriteModesKey)
        }
    }

    static func removeMode(for path: String, from defaults: UserDefaults = .standard) {
        var modes = readFavoriteModes(from: defaults)
        guard modes.removeValue(forKey: path) != nil else { return }
        writeFavoriteModes(modes, to: defaults)
    }
}

nonisolated enum OpeningModeResolver {
    static func mode(for file: URL?, overrides: [String: EditorMode], default defaultMode: EditorMode) -> EditorMode {
        guard let file else { return .wysiwyg }
        var folder = URL(fileURLWithPath: file.persistedPath).deletingLastPathComponent()
        while !folder.path.isEmpty {
            if let mode = overrides[folder.path] { return mode }
            if folder.path == "/" { break }
            folder.deleteLastPathComponent()
        }
        return defaultMode
    }
}
