//
//  DirectoryWatcher.swift
//  md-preview
//

import Cocoa

/// Reports bursts of changes in one folder. The descriptor belongs to the
/// dispatch source and is closed when the watcher stops, whether through
/// `cancel()` or through being released.
@MainActor
final class DirectoryWatcher {
    private let url: URL
    private let onChange: (URL) -> Void
    private var source: DispatchSourceFileSystemObject?
    private var debounce: DispatchWorkItem?

    init(url: URL, onChange: @escaping (URL) -> Void) {
        self.url = url
        self.onChange = onChange
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename, .revoke],
            queue: .main
        )
        source.setEventHandler { [weak self] in self?.scheduleChange() }
        // Closing by value, not through `self`: a watcher released without
        // cancel() must not leak the descriptor either.
        source.setCancelHandler { Darwin.close(fd) }
        self.source = source
        source.resume()
    }

    /// FS events arrive in bursts (Finder rewrites + xattr updates). Coalesce.
    private func scheduleChange() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.onChange(self.url)
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func cancel() {
        debounce?.cancel()
        source?.cancel()
        source = nil
    }

    isolated deinit {
        cancel()
    }
}
