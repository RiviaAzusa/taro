import Cocoa

/// Folders the reader allowed Taro to write to, kept as
/// security-scoped bookmarks across launches.
///
/// A bookmark is a durable permission; the access it opens is scoped to an
/// operation. Every `beginAccess` is paired with `endAccess`, and overlapping
/// operations on one folder share a single started resource.
@MainActor
enum FolderWriteAccess {
    private static let defaultsKey = "ProjectNavigator.WriteAccessBookmarks"
    private static let scope = ScopedAccessRegistry()

    static func remember(_ folder: URL) {
        let folder = folder.standardizedFileURL
        guard let data = try? folder.bookmarkData(options: .withSecurityScope,
                                                  includingResourceValuesForKeys: nil,
                                                  relativeTo: nil) else { return }
        var bookmarks = storedBookmarks
        bookmarks[folder.path] = data
        UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
    }

    /// Starts access through the bookmark of `folder` or of a folder above
    /// it, and returns the folder the access was started on. Returns nil when
    /// no bookmark covers `folder`. Each started access must be ended with
    /// `endAccess(_:)`.
    static func beginAccess(to folder: URL) -> URL? {
        let folder = folder.standardizedFileURL
        var bookmarks = storedBookmarks
        // Resolve before matching: a folder renamed or moved since it was
        // allowed is found at its new location.
        for (path, data) in bookmarks {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: data,
                                     options: [.withSecurityScope, .withoutUI],
                                     relativeTo: nil,
                                     bookmarkDataIsStale: &isStale) else {
                // Keep it: the folder may be on a drive that is not mounted.
                continue
            }
            let resolved = url.standardizedFileURL
            guard folder.isDescendantOrSame(of: resolved), scope.begin(resolved) else { continue }
            if isStale || resolved.path != path {
                bookmarks[path] = nil
                UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
                remember(resolved)
            }
            return resolved
        }
        return nil
    }

    /// Ends one access started by `beginAccess(to:)`.
    static func endAccess(_ root: URL) {
        scope.end(root)
    }

    /// Runs a write while the bookmark's access is open, without a permission
    /// panel of its own. Used for cleanup after a failed operation: deleting an
    /// attachment is a write too, and outliving the access would fail silently.
    static func withScopedAccess<T>(to folder: URL, _ body: () throws -> T) rethrows -> T {
        let root = beginAccess(to: folder)
        defer { if let root { endAccess(root) } }
        return try body()
    }

    static func withAccess<T>(
        to folder: URL,
        presenting window: NSWindow?,
        grantRoot: URL? = nil,
        _ body: @escaping () throws -> T,
        then: @escaping (T) -> Void,
        cancel: @escaping () -> Void = {}
    ) {
        func fail(_ error: Error) {
            if let window, (error as? CocoaError)?.code != .userCancelled {
                NSAlert(error: error).beginSheetModal(for: window)
            }
            cancel()
        }

        // Access lasts for this attempt only, so the retry after the
        // permission panel starts its own instead of inheriting a finished one.
        func attempt() throws -> T {
            try withScopedAccess(to: folder, body)
        }

        func retry() {
            do { then(try attempt()) }
            catch { fail(error) }
        }

        let permissionError: Error
        do {
            then(try attempt())
            return
        } catch {
            guard isPermissionError(error) else { fail(error); return }
            permissionError = error
        }

        guard let window else { fail(permissionError); return }
        let grantFolder = grantRoot.flatMap { folder.isDescendantOrSame(of: $0) ? $0 : nil } ?? folder
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = grantFolder
        panel.prompt = NSLocalizedString("Allow", comment: "Folder write access panel button")
        panel.message = String(
            format: NSLocalizedString("Allow Taro to make files in “%@”.",
                                      comment: "Folder write access panel message"),
            grantFolder.lastPathComponent)
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let chosen = panel.url else { cancel(); return }
            guard folder.isDescendantOrSame(of: chosen) else {
                NSSound.beep()
                cancel()
                return
            }
            remember(chosen)
            retry()
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        if (error as? CocoaError)?.code == .fileWriteNoPermission { return true }
        let error = error as NSError
        return error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES))
    }

    private static var storedBookmarks: [String: Data] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Data] ?? [:]
    }
}

/// The started security-scoped accesses, counted per folder: two operations
/// on the same folder never stop a resource the other one still uses.
@MainActor
final class ScopedAccessRegistry {
    private var counts: [URL: Int] = [:]
    private let start: (URL) -> Bool
    private let stop: (URL) -> Void

    init(
        start: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
        stop: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    ) {
        self.start = start
        self.stop = stop
    }

    /// Starts access to `root` unless it is already open, and counts the caller.
    func begin(_ root: URL) -> Bool {
        let root = root.standardizedFileURL
        if let count = counts[root] {
            counts[root] = count + 1
            return true
        }
        guard start(root) else { return false }
        counts[root] = 1
        return true
    }

    /// Releases one caller. A release without a matching begin is ignored.
    func end(_ root: URL) {
        let root = root.standardizedFileURL
        guard let count = counts[root] else { return }
        guard count > 1 else {
            counts[root] = nil
            stop(root)
            return
        }
        counts[root] = count - 1
    }

    /// How many callers hold `root` open.
    func accessCount(for root: URL) -> Int {
        counts[root.standardizedFileURL] ?? 0
    }
}
