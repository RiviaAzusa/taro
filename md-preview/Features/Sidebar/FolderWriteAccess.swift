import Cocoa

/// Folders the reader allowed Taro to write to, kept as
/// security-scoped bookmarks across launches.
@MainActor
enum FolderWriteAccess {
    private static let defaultsKey = "ProjectNavigator.WriteAccessBookmarks"
    /// Folders whose access is already started in this process.
    private static var accessing: Set<URL> = []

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
    /// it. Returns false when no bookmark covers it.
    static func restore(for folder: URL) -> Bool {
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
            guard folder.isDescendantOrSame(of: resolved),
                  accessing.contains(resolved) || url.startAccessingSecurityScopedResource() else { continue }
            accessing.insert(resolved)
            if isStale || resolved.path != path {
                bookmarks[path] = nil
                UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
                remember(resolved)
            }
            return true
        }
        return false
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

        func retry() {
            do { then(try body()) }
            catch { fail(error) }
        }

        let permissionError: Error
        do {
            then(try body())
            return
        } catch {
            guard isPermissionError(error) else { fail(error); return }
            if restore(for: folder) {
                retry()
                return
            }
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
        if let code = (error as? CocoaError)?.code,
           code == .fileWriteNoPermission || code == .fileReadNoPermission { return true }
        let error = error as NSError
        return error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES))
    }

    private static var storedBookmarks: [String: Data] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Data] ?? [:]
    }
}
