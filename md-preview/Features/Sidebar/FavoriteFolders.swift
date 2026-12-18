//
//  FavoriteFolders.swift
//  md-preview
//

import AppKit

/// Folders the reader added to the favorites of the Project Navigator. A
/// file inside a favorite opens with that folder as the navigator root,
/// instead of the file's own folder, so the reader sees the whole folder
/// every time.
///
/// Reading needs no grant (the sandbox allows read-only access to the
/// whole file system), so plain paths are enough here.
@MainActor
enum FavoriteFolders {
    static let didChangeNotification = Notification.Name("FavoriteFolders.didChange")
    private static let defaultsKey = "ProjectNavigator.PinnedFolders"

    static var all: [URL] { storedFolders(forKey: defaultsKey) }

    static func contains(_ folder: URL) -> Bool {
        all.contains(URL(fileURLWithPath: folder.persistedPath, isDirectory: true))
    }

    /// Adds `folder`, or removes it when it is a favorite already.
    static func toggle(_ folder: URL, defaults: UserDefaults = .standard) {
        let folder = URL(fileURLWithPath: folder.persistedPath, isDirectory: true)
        var folders = storedFolders(forKey: defaultsKey, defaults: defaults)
        if let index = folders.firstIndex(of: folder) {
            folders.remove(at: index)
            OpeningModeSetting.removeMode(for: folder.path, from: defaults)
        } else {
            folders.append(folder)
        }
        defaults.set(folders.map(\.path), forKey: defaultsKey)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// The favorite to show when the app has no window: the one the
    /// navigator showed last, else the first. Nil without a favorite. For
    /// a favorite inside another, the outer one, the same root a file in it
    /// opens with, so the window shows one tree with or without a file.
    static var folderForEmptyApp: URL? {
        let favorites = all.filter(\.isExistingDirectory)
        guard let shown = RecentFolders.recorded.first(where: favorites.contains) ?? favorites.first else {
            return nil
        }
        return root(containing: shown, among: favorites)
    }

    /// The workspace to reopen at launch: the newest accessible recent
    /// folder, whether favorite or not, else the existing favorite fallback.
    static func folderForLaunch(recentFolders: [URL], favorites: [URL]) -> URL? {
        if let recent = recentFolders.first(where: \.isExistingDirectory) { return recent }
        let favorites = favorites.filter(\.isExistingDirectory)
        guard let favorite = favorites.first else { return nil }
        return root(containing: favorite, among: favorites)
    }

    /// The newest file of File > Open Recent that is inside `folder`.
    static func lastOpenedFile(in folder: URL) -> URL? {
        NSDocumentController.shared.recentDocumentURLs.first {
            URL(fileURLWithPath: $0.persistedPath).isDescendantOrSame(of: folder)
                && FileManager.default.fileExists(atPath: $0.path)
        }
    }

    /// The outermost favorite that contains `fileURL`. The outer one wins:
    /// a reader who adds a folder above an earlier favorite wants the
    /// larger view.
    static func root(containing fileURL: URL, among favorites: [URL]? = nil) -> URL? {
        let file = URL(fileURLWithPath: fileURL.persistedPath)
        return (favorites ?? all)
            .filter { file.isDescendantOrSame(of: $0) && $0.isExistingDirectory }
            .min { $0.pathComponents.count < $1.pathComponents.count }
    }

    /// The root for a file inside a favorite: `current` when the navigator
    /// already shows that favorite or a folder above it, else the favorite.
    /// Nil when no favorite contains the file.
    static func root(for fileURL: URL, keeping current: URL?) -> URL? {
        guard let favorite = root(containing: fileURL) else { return nil }
        if let current, favorite.isDescendantOrSame(of: URL(fileURLWithPath: current.persistedPath)) {
            return current
        }
        return favorite
    }
}

/// The folders the Project Navigator showed last, newest first, for the
/// Recent part of the folder menu.
@MainActor
enum RecentFolders {
    private static let defaultsKey = "ProjectNavigator.RecentFolders"
    private static let storedLimit = 8
    private static let menuLimit = 5

    /// The folders the navigator showed, newest first.
    static var recorded: [URL] { storedFolders(forKey: defaultsKey) }

    static func record(_ folder: URL) {
        let folder = URL(fileURLWithPath: folder.persistedPath, isDirectory: true)
        let folders = [folder] + recorded.filter { $0 != folder }
        UserDefaults.standard.set(folders.prefix(storedLimit).map(\.path), forKey: defaultsKey)
    }

    /// What the menu lists: `root` first, then the recorded folders, then
    /// the folders of File > Open Recent, so the list is not empty before
    /// the navigator has shown anything. Favorites have their own section.
    static func menuFolders(root: URL, favorites: [URL]) -> [URL] {
        let documentFolders = NSDocumentController.shared.recentDocumentURLs.map {
            FavoriteFolders.root(containing: $0, among: favorites)
                ?? URL(fileURLWithPath: $0.deletingLastPathComponent().persistedPath, isDirectory: true)
        }
        var seen = Set(favorites)
        let root = URL(fileURLWithPath: root.persistedPath, isDirectory: true)
        return Array(([root] + recorded + documentFolders)
            .filter { seen.insert($0).inserted && $0.isExistingDirectory }
            .prefix(menuLimit))
    }
}

@MainActor
private func storedFolders(forKey key: String, defaults: UserDefaults = .standard) -> [URL] {
    var seen = Set<String>()
    return (defaults.stringArray(forKey: key) ?? []).compactMap { path in
        let canonical = URL(fileURLWithPath: path, isDirectory: true).persistedPath
        guard seen.insert(canonical).inserted else { return nil }
        return URL(fileURLWithPath: canonical, isDirectory: true)
    }
}
