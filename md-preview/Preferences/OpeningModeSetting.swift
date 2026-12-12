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
        return inheritedMode(for: file, overrides: overrides)?.mode ?? defaultMode
    }

    static func inheritedMode(for url: URL, overrides: [String: EditorMode]) -> (folder: URL, mode: EditorMode)? {
        var folder = URL(fileURLWithPath: url.persistedPath).deletingLastPathComponent()
        while !folder.path.isEmpty {
            if let mode = overrides[folder.path] { return (folder, mode) }
            if folder.path == "/" { break }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    static func displayPath(for folder: URL, among favorites: [URL]) -> String {
        let parts = folder.standardizedFileURL.pathComponents
        let others = favorites.map { $0.standardizedFileURL.pathComponents }.filter { $0 != parts }
        for length in parts.indices {
            let suffix = parts.suffix(length + 1)
            if !others.contains(where: { $0.suffix(length + 1).elementsEqual(suffix) }) {
                return suffix.first == "/" ? folder.path : suffix.joined(separator: "/")
            }
        }
        return folder.path
    }
}
