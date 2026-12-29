import CoreServices
import CryptoKit
import Foundation
import Markdown

actor WorkspaceContentIndex {
    static let shared = WorkspaceContentIndex()

    nonisolated struct Entry: Codable, Sendable {
        let path: String
        let modified: Date
        let size: Int
        let body: String
        let offset: Int
        let headings: [MarkdownTOC.RawHeading]
        let tags: [MarkdownTagParser.Tag]

        init(path: String, modified: Date, size: Int, source: String?) {
            self.path = path
            self.modified = modified
            self.size = size
            let split = MarkdownFrontmatter.split(source ?? "")
            body = split.body
            offset = split.bodyLineOffset
            let document = Document(parsing: body)
            headings = MarkdownTOC.extractHeadings(in: document, body: body, offset: offset)
            tags = MarkdownTagParser.parse(in: document, yaml: split.format == .yaml ? split.raw : nil, offset: offset)
        }
    }

    private final class Workspace {
        var entries: [String: Entry] = [:]
        var watcher: WorkspaceWatcher?
        var paths: [String]?
        var generation = 0
        var loaded = false
        var dirty = true
        var changed = Set<String>()
        var lastUsed = Date()
    }

    private var roots: [URL: Workspace] = [:]
    private let directory: URL
    private let writer = DispatchQueue(label: "Taro.search-index", qos: .utility)

    init(directory: URL = URL.cachesDirectory.appending(path: "Taro/search-index")) {
        self.directory = directory
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            writer.async { continuation.resume() }
        }
    }

    private func invalidate(_ root: URL, paths: [String]?) {
        guard let workspace = roots[root] else { return }
        workspace.generation += 1
        workspace.paths = nil
        if let paths { workspace.changed.formUnion(paths) }
        else { workspace.dirty = true }
    }

    private func workspace(for root: URL) -> Workspace {
        if let workspace = roots[root] {
            workspace.lastUsed = Date()
            return workspace
        }
        if roots.count >= 4, let oldest = roots.min(by: { $0.value.lastUsed < $1.value.lastUsed }) {
            roots[oldest.key] = nil
        }
        let workspace = Workspace()
        workspace.watcher = WorkspaceWatcher(root: root) { [weak self] paths in
            Task { await self?.invalidate(root, paths: paths) }
        }
        roots[root] = workspace
        return workspace
    }

    func paths(for url: URL) throws -> [String] {
        try Task.checkCancellation()
        let root = url.standardizedFileURL.resolvingSymlinksInPath()
        let workspace = workspace(for: root)
        if let paths = workspace.paths, workspace.watcher != nil { return paths }
        let paths = ProjectFileIndex.build(root: root).candidates.map(\.relativePath)
        try Task.checkCancellation()
        workspace.paths = paths
        return paths
    }

    func snapshot(for url: URL) async throws -> [Entry] {
        try Task.checkCancellation()
        let root = url.standardizedFileURL.resolvingSymlinksInPath()
        let workspace = workspace(for: root)
        if !workspace.dirty, workspace.changed.isEmpty, workspace.watcher != nil {
            return Array(workspace.entries.values)
        }

        let hash = SHA256.hash(data: Data(root.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let cache = directory.appending(path: hash + ".plist")
        if !workspace.loaded {
            workspace.loaded = true
            if let data = try? Data(contentsOf: cache),
               let saved = try? PropertyListDecoder().decode([String: Entry].self, from: data) {
                workspace.entries = saved
            }
        }

        let previous = workspace.entries
        let changed = workspace.changed
        let full = workspace.dirty || workspace.watcher == nil || changed.contains { previous[$0] == nil }
        let paths = full ? try self.paths(for: root) : Array(changed)
        workspace.generation += 1
        let generation = workspace.generation
        let entries = try await Self.parallel(paths) { path -> Entry? in
            let file = root.appending(path: path)
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let modified = values.contentModificationDate, let size = values.fileSize else { return nil }
            if let old = previous[path], old.modified == modified, old.size == size, !changed.contains(path) {
                return old
            }
            let source = try? String(contentsOf: file, encoding: .utf8)
            try Task.checkCancellation()
            return Entry(path: path, modified: modified, size: size, source: source)
        }
        var result = full ? [:] : previous
        if !full { for path in paths { result[path] = nil } }
        for entry in entries { result[entry.path] = entry }
        if roots[root] === workspace, workspace.generation == generation {
            workspace.dirty = false
            workspace.changed.removeAll()
            workspace.entries = result
            workspace.paths = Array(result.keys)
            if previous.count != result.count || !changed.isEmpty || entries.contains(where: {
                previous[$0.path]?.modified != $0.modified || previous[$0.path]?.size != $0.size
            }) {
                writer.async { [directory, result] in
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    guard let data = try? PropertyListEncoder().encode(result) else { return }
                    try? data.write(to: cache, options: .atomic)
                }
            }
        }
        return Array(result.values)
    }

    nonisolated static func parallel<Input: Sendable, Output: Sendable>(
        _ inputs: [Input], transform: @escaping @Sendable (Input) throws -> Output?
    ) async throws -> [Output] {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: [Output].self) { group in
            let workers = min(inputs.count, 8)
            for start in 0..<workers {
                group.addTask {
                    var batch: [Output] = []
                    for index in stride(from: start, to: inputs.count, by: workers) {
                        try Task.checkCancellation()
                        if let value = try transform(inputs[index]) { batch.append(value) }
                    }
                    return batch
                }
            }
            var result: [Output] = []
            for try await batch in group { result += batch }
            try Task.checkCancellation()
            return result
        }
    }
}

private nonisolated final class WorkspaceWatcher {
    final class Handler {
        let prefix: String
        let notify: @Sendable ([String]?) -> Void

        init(root: URL, notify: @escaping @Sendable ([String]?) -> Void) {
            prefix = root.path + "/"
            self.notify = notify
        }
    }

    private let stream: FSEventStreamRef

    init?(root: URL, notify: @escaping @Sendable ([String]?) -> Void) {
        let handler = Handler(root: root, notify: notify)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { _ = Unmanaged<Handler>.fromOpaque($0!).retain(); return $0 },
            release: { Unmanaged<Handler>.fromOpaque($0!).release() }, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        guard let stream = withExtendedLifetime(handler, {
            FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
                guard let info else { return }
                let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
                let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var files: [String] = []
                for index in 0..<count {
                    let path = String(cString: names[index])
                    let event = Int(flags[index])
                    if event & kFSEventStreamEventFlagMustScanSubDirs != 0 ||
                        event & kFSEventStreamEventFlagItemIsFile == 0 || !path.hasPrefix(handler.prefix) {
                        handler.notify(nil)
                        return
                    }
                    if MarkdownFileTypes.extensions.contains((path as NSString).pathExtension.lowercased()) {
                        files.append(String(path.dropFirst(handler.prefix.count)))
                    }
                }
                if !files.isEmpty { handler.notify(files) }
            }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.1, FSEventStreamCreateFlags(flags))
        }) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .global(qos: .utility))
        guard FSEventStreamStart(stream) else { return nil }
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
