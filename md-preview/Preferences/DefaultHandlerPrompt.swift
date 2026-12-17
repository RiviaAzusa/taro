//
//  DefaultHandlerPrompt.swift
//  md-preview
//

import AppKit
import UniformTypeIdentifiers

/// Whether Taro is the app macOS opens Markdown files with, and how to make
/// it so. Shared by the first-open question below and the General Settings
/// row, so both read and write the system the same way.
nonisolated enum DefaultHandlerPrompt {
    static let eligibleKey = "MarkdownPreview.defaultHandlerHintEligible"

    struct ReadingHistory {
        private var first: URL?

        mutating func record(_ file: URL) -> Bool {
            let identity = file.resolvingSymlinksInPath().standardizedFileURL
            if let first { return first != identity }
            first = identity
            return false
        }
    }

    /// Set once the reader has answered the question.
    static let didAskKey = "MarkdownPreview.didOfferAsDefaultHandler"

    /// Whether Taro asks to become the system's default app for Markdown
    /// files. The question is asked once. Answering it — either way — settles
    /// the stored flag, and being the default already counts as answered.
    enum Decision: Equatable {
        /// Ask, then open the file as usual.
        case ask
        /// Nothing to ask: already answered, or Taro already opens `.md` files.
        case skip
    }

    /// `currentHandlerBundleID` is the app macOS opens a Markdown file with
    /// today, nil when the system reports none.
    static func decision(hasAsked: Bool,
                         currentHandlerBundleID: String?,
                         ownBundleID: String?) -> Decision {
        if hasAsked { return .skip }
        if isDefault(currentHandlerBundleID: currentHandlerBundleID, ownBundleID: ownBundleID) {
            return .skip
        }
        return .ask
    }

    /// An unknown own identifier must not make every app look like the default.
    static func isDefault(currentHandlerBundleID: String?, ownBundleID: String?) -> Bool {
        guard let currentHandlerBundleID, let ownBundleID else { return false }
        return currentHandlerBundleID == ownBundleID
    }

    static func markAsked(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: didAskKey)
    }
}

@MainActor
extension DefaultHandlerPrompt {
    /// What the General Settings row shows about the current handler.
    @MainActor
    struct Status: Equatable {
        var isDefault: Bool
        /// The app that opens Markdown files when Taro does not.
        var otherAppName: String?

        /// Read from the system every time: the reader may change the default
        /// in Finder while Settings is open.
        static var current: Status {
            let handlerURL = currentHandlerURL
            let taroIsDefault = DefaultHandlerPrompt.isDefault(currentHandlerBundleID: bundleID(of: handlerURL),
                                                               ownBundleID: Bundle.main.bundleIdentifier)
            return Status(isDefault: taroIsDefault,
                          otherAppName: taroIsDefault ? nil : handlerURL.map(appName(of:)))
        }
    }

    /// The type Finder knows `.md` files by.
    static var markdownType: UTType? {
        UTType("net.daringfireball.markdown") ?? UTType(filenameExtension: "md")
    }

    /// The app macOS opens Markdown files with today, nil when the system
    /// reports none.
    static var currentHandlerURL: URL? {
        guard let markdownType else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: markdownType)
    }

    static var currentHandlerBundleID: String? {
        bundleID(of: currentHandlerURL)
    }

    /// Registers this copy of Taro as the app for Markdown files.
    static func setAsDefault() async throws {
        guard let markdownType else { return }
        try await NSWorkspace.shared.setDefaultApplication(
            at: Bundle.main.bundleURL,
            toOpen: markdownType
        )
    }

    private static func bundleID(of appURL: URL?) -> String? {
        appURL.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static func appName(of appURL: URL) -> String {
        FileManager.default.displayName(atPath: appURL.path)
            .replacingOccurrences(of: ".app", with: "")
    }
}
