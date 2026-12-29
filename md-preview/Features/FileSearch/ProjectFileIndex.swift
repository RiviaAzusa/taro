//
//  ProjectFileIndex.swift
//  md-preview
//
//  Walks a project folder and caches independent document-search and
//  all-file navigator snapshots. Kept free of AppKit so the SPM helper tests
//  can exercise the walk against a temporary directory without a GUI host.
//

import Foundation

actor ProjectFileIndex {

    enum Scope: Sendable, Hashable {
        case documents
        case navigator(FileTreeSettings)

        static let allFiles = Scope.navigator(FileTreeSettings(mode: .all))
    }

    /// The files under one root at one moment.
    struct Snapshot: Sendable, Equatable {
        let root: URL
        let scope: Scope
        let candidates: [FileSearchMatcher.Candidate]
        /// True when the walk stopped at a cap rather than at the end of the
        /// tree. The palette says so rather than quietly showing a partial
        /// answer as if it were the whole project.
        let isTruncated: Bool

        init(root: URL, candidates: [FileSearchMatcher.Candidate], isTruncated: Bool,
             scope: Scope = .documents) {
            self.root = root
            self.scope = scope
            self.candidates = candidates
            self.isTruncated = isTruncated
        }

        /// Candidates carry a relative path rather than a URL so the matcher
        /// stays a string algorithm; the root puts them back together.
        func url(at position: Int) -> URL? {
            guard candidates.indices.contains(position) else { return nil }
            return root.appending(path: candidates[position].relativePath)
        }
    }

    static let shared = ProjectFileIndex()

    private struct Cached {
        let snapshot: Snapshot
        let builtAt: Date
    }

    private struct CacheKey: Hashable {
        let root: URL
        let scope: Scope
    }

    private var cache: [CacheKey: Cached] = [:]
    /// Builds in progress, so two palettes opening at once walk the tree once.
    private var builds: [CacheKey: Task<Snapshot, Never>] = [:]

    private let cacheLifetime: TimeInterval
    private let now: @Sendable () -> Date

    init(cacheLifetime: TimeInterval = 5, now: @escaping @Sendable () -> Date = Date.init) {
        self.cacheLifetime = cacheLifetime
        self.now = now
    }

    /// The project's files, walking the tree only when what is cached has gone
    /// stale. Five seconds is chosen to cover the realistic case — the reader
    /// creates a file and immediately goes looking for it — without a
    /// recursive watcher over the whole tree, which costs real resources.
    func snapshot(for root: URL, scope: Scope = .documents) async -> Snapshot {
        let key = CacheKey(root: root.standardizedFileURL, scope: scope)

        if let cached = cache[key], now().timeIntervalSince(cached.builtAt) < cacheLifetime {
            return cached.snapshot
        }
        if let inFlight = builds[key] {
            return await inFlight.value
        }

        let build = Task { @concurrent in Self.build(root: key.root, scope: scope) }
        builds[key] = build
        let snapshot = await build.value
        builds[key] = nil
        cache[key] = Cached(snapshot: snapshot, builtAt: now())
        return snapshot
    }

    /// Drops both scopes cached for a root, so the next open rebuilds.
    func invalidate(root: URL) {
        let root = root.standardizedFileURL
        cache = cache.filter { $0.key.root != root }
    }

    // MARK: - Walking

    /// The caps are parameters so the tests can exceed them without building
    /// a twenty-thousand-file fixture.
    nonisolated static func build(root: URL,
                                  scope: Scope = .documents,
                                  maximumFileCount: Int = ProjectFileIndex.maximumFileCount,
                                  maximumDepth: Int = ProjectFileIndex.maximumDepth) -> Snapshot {
        let rootComponents = root.standardizedFileURL.pathComponents
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey],
            // `skipsPackageDescendants` keeps the walk out of `.app`, `.rtfd`
            // and friends, which are directories but are not folders a reader
            // is browsing.
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return Snapshot(root: root, candidates: [], isTruncated: false, scope: scope)
        }

        var candidates: [FileSearchMatcher.Candidate] = []
        var isTruncated = false

        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey])
            let isPackage = values?.isPackage == true

            let directory = values?.isDirectory == true && !isPackage
            guard directory || isPackage || values?.isRegularFile == true else { continue }
            let components = url.standardizedFileURL.pathComponents
            guard components.count > rootComponents.count,
                  Array(components.prefix(rootComponents.count)) == rootComponents else { continue }
            let relativePath = components.dropFirst(rootComponents.count).joined(separator: "/")

            let included: Bool
            switch scope {
            case .documents:
                included = directory ? !prunedDirectoryNames.contains(url.lastPathComponent)
                    : MarkdownFileTypes.extensions.contains(url.pathExtension.lowercased())
            case .navigator(let settings):
                included = settings.includes(url, relativePath: relativePath, isDirectory: directory)
            }
            if directory {
                if !included || enumerator.level >= maximumDepth { enumerator.skipDescendants() }
                continue
            }
            guard included else { continue }
            guard candidates.count < maximumFileCount else {
                isTruncated = true
                break
            }

            candidates.append(FileSearchMatcher.Candidate(fileName: url.lastPathComponent,
                                                          relativePath: relativePath))
        }

        return Snapshot(root: root, candidates: candidates, isTruncated: isTruncated, scope: scope)
    }

    /// Dependency and build directories. Without this a walk rooted at a real
    /// project is dominated by thousands of vendored `.md` files nobody is
    /// looking for, which pushes the reader's own notes off the list.
    nonisolated static let prunedDirectoryNames: Set<String> = [
        "node_modules", ".git", ".build", "DerivedData", "build", "Pods",
        "Carthage", "vendor", "target", "venv", ".venv", "__pycache__"
    ]

    nonisolated static let maximumFileCount = 20_000
    nonisolated static let maximumDepth = 12
}
