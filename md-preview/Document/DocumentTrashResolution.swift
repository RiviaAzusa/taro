//
//  DocumentTrashResolution.swift
//  md-preview
//

import Foundation

/// What a file or folder moved to the Trash takes with it among the open
/// documents, and what each of their windows does afterwards.
nonisolated enum DocumentTrashResolution {
    struct Confirmation: OptionSet {
        let rawValue: Int

        static let nonEmptyFolder = Self(rawValue: 1 << 0)
        static let unsavedDocuments = Self(rawValue: 1 << 1)
    }

    static func confirmation(for url: URL, hasUnsavedDocuments: Bool) -> Confirmation {
        var reasons: Confirmation = []
        if url.hasDirectoryPath, !FolderEmptiness.isEmpty(url) { reasons.insert(.nonEmptyFolder) }
        if hasUnsavedDocuments { reasons.insert(.unsavedDocuments) }
        return reasons
    }

    /// How a window continues once its document left for the Trash.
    enum Disposition: Equatable {
        /// The window keeps its sidebar and shows the empty page.
        case showEmptyState
        /// Other tabs remain, or there is no folder to browse: the tab closes.
        case closeWindow
    }

    /// True when `candidate` is `trashed` itself or lies inside it. Whole
    /// path components are compared, so trashing `/foo` spares `/foobar.md`.
    static func affects(_ candidate: URL, trashed: URL) -> Bool {
        candidate.standardizedFileURL.isDescendantOrSame(of: trashed)
    }

    /// A window whose only tab left for the Trash stays open on its folder.
    /// With other tabs the tab simply closes, and a window with no folder to
    /// show has nothing to stay for.
    static func disposition(isOnlyTab: Bool, hasFolder: Bool) -> Disposition {
        isOnlyTab && hasFolder ? .showEmptyState : .closeWindow
    }
}

/// Whether a folder about to be trashed is empty, for the confirmation.
nonisolated enum FolderEmptiness {
    /// True only when the folder has no entry at all. Hidden files count,
    /// and so does `.DS_Store`: the reader is asked about anything but a
    /// truly empty folder, and a wrong "not empty" costs one confirmation.
    /// A folder that cannot be read counts as not empty.
    static func isEmpty(_ folder: URL, fileManager: FileManager = .default) -> Bool {
        (try? fileManager.contentsOfDirectory(atPath: folder.path).isEmpty) ?? false
    }
}

/// What the document area of a window shows: a document, or the empty page
/// that stays after the last document left for the Trash.
nonisolated struct DocumentCanvasState: Equatable {
    private(set) var isEmpty = false

    /// Any document load — a file picked in the sidebar, a new document —
    /// replaces the empty page.
    mutating func showDocument() {
        isEmpty = false
    }

    /// The document left for the Trash and the window stays.
    mutating func showEmptyPage() {
        isEmpty = true
    }
}
