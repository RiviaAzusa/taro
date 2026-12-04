//
//  OpenTargetsModel.swift
//  md-preview
//
//  The "Open documents in" picker's list. Not a stored preference of its own:
//  it mirrors the default the open-target catalog persists, and is rebuilt when
//  the General pane appears so editors installed since launch show up.
//

import AppKit
import Observation

@Observable
@MainActor
final class OpenTargetsModel {
    static let shared = OpenTargetsModel()

    private(set) var choices: [OpenTargetChoice] = []
    private(set) var selectedID = ""

    var openTargetID: String {
        get { selectedID }
        set { setOpenTargetID(newValue) }
    }

    /// Records the chosen app as the default and tells open documents so their
    /// "Open with" affordances agree.
    func setOpenTargetID(_ id: String) {
        guard id != selectedID,
              let choice = choices.first(where: { $0.id == id }) else { return }
        selectedID = id
        switch choice.selection {
        case .editor(let candidate): OpenTargetCatalog.setDefaultEditor(candidate)
        case .llm(let candidate): OpenTargetCatalog.setDefaultLLM(candidate)
        }
        appDelegate?.refreshOpenTargetsInOpenDocuments()
    }

    /// Re-reads installed apps and the persisted default. Called when the
    /// General pane appears so newly installed editors show up without a
    /// relaunch.
    func reload() {
        let llmApps = OpenTargetCatalog.llmCandidates()
        let editors = OpenTargetCatalog.markdownEditorCandidates()

        choices =
            llmApps.map { OpenTargetChoice(llm: $0) }
            + editors.map { OpenTargetChoice(editor: $0) }

        let current = OpenTargetCatalog.resolveDefaultOpenAction(
            editors: editors,
            defaultEditor: OpenTargetCatalog.resolveDefaultEditor(among: editors),
            llmApps: llmApps,
            defaultLLM: OpenTargetCatalog.resolveDefaultLLM(among: llmApps)
        )
        guard let current else { return }

        let match = choices.first { choice in
            switch (choice.selection, current) {
            case let (.llm(lhs), .llm(rhs)): return lhs.target.id == rhs.target.id
            case let (.editor(lhs), .editor(rhs)): return OpenTargetCatalog.sameEditor(lhs, rhs)
            default: return false
            }
        }
        guard let match, match.id != selectedID else { return }
        // Mirroring the persisted default is not a reader choice, so it must
        // not write the default back.
        selectedID = match.id
    }
}

struct OpenTargetChoice: Identifiable {
    let id: String
    let title: String
    let icon: NSImage
    let isAIApp: Bool
    let selection: OpenActionSelection

    @MainActor
    init(llm candidate: LLMCandidate) {
        id = "llm:\(candidate.target.id)"
        title = candidate.target.title
        icon = OpenTargetCatalog.icon(for: candidate.appURL, size: 16)
        isAIApp = true
        selection = .llm(candidate)
    }

    @MainActor
    init(editor candidate: EditorCandidate) {
        let canonicalPath = OpenTargetCatalog.canonicalAppURL(candidate.url).path
        id = "editor:\(candidate.bundleID ?? "unknown"):\(canonicalPath)"
        title = OpenTargetCatalog.displayName(for: candidate.url)
        icon = OpenTargetCatalog.icon(for: candidate.url, size: 16)
        isAIApp = false
        selection = .editor(candidate)
    }
}
