//
//  DefaultHandlerPrompt.swift
//  md-preview
//

import Foundation

/// Whether Taro asks to become the system's default app for Markdown files.
///
/// The question is asked once. Answering it — either way — settles the
/// stored flag, and being the default already counts as answered.
nonisolated enum DefaultHandlerPrompt {
    /// Set once the reader has answered the question.
    static let didAskKey = "MarkdownPreview.didOfferAsDefaultHandler"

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
        if let currentHandlerBundleID, currentHandlerBundleID == ownBundleID { return .skip }
        return .ask
    }

    static func markAsked(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: didAskKey)
    }
}
