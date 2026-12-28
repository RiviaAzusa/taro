//
//  DocumentWindowController+OpenTargets.swift
//  md-preview
//
//  External application menu and document handoff.
//

import Cocoa

extension DocumentWindowController {
    func makeOpenActionsItem(willBeInsertedIntoToolbar: Bool) -> NSToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: .openActions)
        let open = NSLocalizedString("Open", comment: "Open toolbar item label")
        item.label = open
        item.paletteLabel = open
        item.menu.delegate = self
        item.target = self
        item.action = #selector(openActionsPrimaryAction(_:))
        item.showsIndicator = true
        if willBeInsertedIntoToolbar { openActionsItem = item }
        configureOpenActions(item)
        return item
    }

    @objc private func openPreviewFile(_ sender: Any?) {
        if let url = mainSplit.filePreview?.fileURL {
            mainSplit.navigator.openExternalFile(url)
        }
    }

    func refreshOpenTargets() {
        if let openActionsItem { configureOpenActions(openActionsItem) }
    }

    private func configureOpenActions(_ item: NSMenuToolbarItem) {
        let app: URL?
        let title: String
        if let url = mainSplit.filePreview?.fileURL {
            app = NSWorkspace.shared.urlForApplication(toOpen: url)
            title = app.map { localizedOpenIn(displayName(for: $0)) } ?? L("Open with Default Application")
        } else {
            switch openTargets().selection {
            case .editor(let editor):
                app = editor.url
                title = localizedOpenIn(displayName(for: editor.url))
            case .llm(let candidate):
                app = candidate.appURL
                title = localizedOpenIn(candidate.target.title)
            case nil:
                app = nil
                title = L("Open document in another app")
            }
        }
        item.toolTip = title
        item.image = app.map { OpenTargetCatalog.icon(for: $0, size: 20) }
            ?? NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: title)
    }

    func localizedOpenIn(_ applicationName: String) -> String {
        String(
            format: NSLocalizedString("Open in %@", comment: "Open toolbar item for a named application"),
            applicationName
        )
    }

    private func openTargets() -> (editors: [EditorCandidate], apps: [LLMCandidate], selection: OpenActionSelection?) {
        let editors = currentEditorCandidates()
        let apps = llmCandidates()
        let selection = OpenTargetCatalog.resolveDefaultOpenAction(
            editors: editors, defaultEditor: resolveDefaultEditor(among: editors),
            llmApps: apps, defaultLLM: OpenTargetCatalog.resolveDefaultLLM(among: apps)
        )
        return (editors, apps, selection)
    }

    // Load application icons only when the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if mainSplit.isPreviewing {
            let title = openActionsItem?.toolTip ?? L("Open with Default Application")
            menu.addItem(withTitle: title, action: #selector(openPreviewFile(_:)), keyEquivalent: "").target = self
            return
        }
        guard currentFileURL != nil || isPendingNewDocument else {
            menu.addItem(disabledItem(NSLocalizedString("No document open", comment: "Open menu empty state")))
            return
        }
        let (editorCandidates, llmCandidates, defaultAction) = openTargets()
        if editorCandidates.isEmpty && llmCandidates.isEmpty {
            menu.addItem(disabledItem(NSLocalizedString("No apps available", comment: "Open menu empty state")))
            return
        }

        if !llmCandidates.isEmpty {
            menu.addItem(disabledItem(NSLocalizedString("AI Apps", comment: "Open menu section header")))
            addLLMItems(llmCandidates, selection: defaultAction, to: menu)
        }
        if !editorCandidates.isEmpty {
            if !llmCandidates.isEmpty { menu.addItem(.separator()) }
            menu.addItem(disabledItem(NSLocalizedString("Editors", comment: "Open menu section header")))
            addEditorItems(editorCandidates, selection: defaultAction, to: menu)
        }
    }

    private func addLLMItems(_ candidates: [LLMCandidate], selection: OpenActionSelection?, to menu: NSMenu) {
        for candidate in candidates {
            let selected: Bool
            if case .llm(let defaultCandidate) = selection {
                selected = candidate.target.id == defaultCandidate.target.id
            } else {
                selected = false
            }
            menu.addItem(openTargetItem(title: candidate.target.title, appURL: candidate.appURL,
                                        action: #selector(pickLLMTarget(_:)), value: candidate.target.id,
                                        selected: selected))
        }
    }

    private func addEditorItems(_ candidates: [EditorCandidate], selection: OpenActionSelection?, to menu: NSMenu) {
        for candidate in candidates {
            let selected: Bool
            if case .editor(let defaultCandidate) = selection {
                selected = sameEditor(candidate, defaultCandidate)
            } else {
                selected = false
            }
            menu.addItem(openTargetItem(title: displayName(for: candidate.url), appURL: candidate.url,
                                        action: #selector(pickEditor(_:)), value: candidate,
                                        selected: selected))
        }
    }

    private func openTargetItem(title: String, appURL: URL, action: Selector,
                                value: Any, selected: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.image = OpenTargetCatalog.icon(for: appURL, size: 16)
        item.state = selected ? .on : .off
        return item
    }

    @objc private func openActionsPrimaryAction(_ sender: Any?) {
        if mainSplit.isPreviewing { return openPreviewFile(sender) }
        guard let defaultAction = openTargets().selection else {
            NSSound.beep()
            return
        }

        switch defaultAction {
        case .editor(let editor):
            launchCurrentDocument(with: editor.url)
        case .llm(let target):
            openInLLM(target)
        }
    }

    // MARK: - Open in LLM

    private static let llmDeepLinkCharacterLimit = 12_000
    private static let claudeColdLaunchDeepLinkDelay: TimeInterval = 1.25
    private static let chatGPTColdLaunchFileOpenDelay: TimeInterval = 1.25

    func llmCandidates() -> [LLMCandidate] {
        OpenTargetCatalog.llmCandidates()
    }

    @objc private func pickLLMTarget(_ sender: NSMenuItem) {
        guard let targetID = sender.representedObject as? String,
              let candidate = llmCandidates().first(where: { $0.target.id == targetID }) else { return }
        openInLLM(candidate)
    }

    private func openInLLM(_ candidate: LLMCandidate) {
        selected?.prepareHandoff(embeddingMarkdown: candidate.target.handoff == .claudeCodeDesktop) { [weak self] url, body in
            self?.sendToLLM(candidate, fileURL: url, markdown: body)
        }
    }

    private func sendToLLM(_ candidate: LLMCandidate, fileURL: URL, markdown: String?) {
        let folderURL = fileURL.deletingLastPathComponent()

        switch candidate.target.handoff {
        case .codexDesktop:
            let prompt = llmPathPrompt(for: fileURL)
            if let url = codexDeepLink(prompt: prompt, folderURL: folderURL) {
                openLink(url, candidate: candidate)
            } else {
                copyPromptAndOpen(candidate: candidate, prompt: prompt)
            }
        case .claudeCodeDesktop:
            guard let markdown else { return }
            let prompt = llmEmbeddedMarkdownPrompt(for: fileURL, markdown: markdown)
            if prompt.count <= Self.llmDeepLinkCharacterLimit,
               let url = claudeCodeDeepLink(prompt: prompt, folderURL: folderURL) {
                openDeepLink(url, afterLaunchingIfNeeded: candidate, delay: Self.claudeColdLaunchDeepLinkDelay)
            } else {
                copyPromptAndOpen(candidate: candidate, prompt: prompt)
            }
        case .chatGPTDocumentOpen:
            openDocumentInChatGPT(fileURL, candidate: candidate)
        default:
            let prompt = llmPathPrompt(for: fileURL)
            copyPromptAndOpen(candidate: candidate, prompt: prompt)
        }
    }

    private func openLink(_ url: URL, candidate: LLMCandidate) {
        if !NSWorkspace.shared.open(url) { showOpenFailure(candidate.appURL) }
    }

    private func openDeepLink(_ url: URL, afterLaunchingIfNeeded candidate: LLMCandidate, delay: TimeInterval) {
        guard !isRunning(candidate) else {
            openLink(url, candidate: candidate)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: candidate.appURL,
            configuration: configuration
        ) { [weak self] _, error in
            if let error {
                self?.showOpenFailure(candidate.appURL, error: error)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self?.openLink(url, candidate: candidate)
            }
        }
    }

    private func openDocumentInChatGPT(_ fileURL: URL, candidate: LLMCandidate) {
        if isRunning(candidate) {
            launch(fileURL, with: candidate.appURL)
            return
        }

        let delay = Self.chatGPTColdLaunchFileOpenDelay
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: candidate.appURL,
            configuration: configuration
        ) { [weak self] _, error in
            if let error {
                self?.showOpenFailure(candidate.appURL, error: error)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self?.launch(fileURL, with: candidate.appURL)
            }
        }
    }

    private func isRunning(_ candidate: LLMCandidate) -> Bool {
        candidate.target.bundleIDs.contains { bundleID in
            !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }
    }

    private func copyPromptAndOpen(candidate: LLMCandidate, prompt: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(prompt, forType: .string) else {
            showHandoffError(NSLocalizedString("Could not copy the prompt.", comment: "Clipboard handoff failure"))
            return
        }
        showPromptCopied()

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: candidate.appURL,
            configuration: configuration
        ) { [weak self] _, error in
            if let error { self?.showOpenFailure(candidate.appURL, error: error) }
        }
    }

    private func codexDeepLink(prompt: String, folderURL: URL) -> URL? {
        var components = URLComponents()
        components.scheme = "codex"
        components.host = "new"
        components.queryItems = [
            URLQueryItem(name: "prompt", value: prompt),
            URLQueryItem(name: "path", value: folderURL.path)
        ]
        return components.url
    }

    private func claudeCodeDeepLink(prompt: String, folderURL: URL) -> URL? {
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "code"
        components.path = "/new"
        components.queryItems = [
            URLQueryItem(name: "q", value: prompt),
            URLQueryItem(name: "folder", value: folderURL.path)
        ]
        return components.url
    }

    private func llmPathPrompt(for fileURL: URL) -> String {
        """
        Open this Markdown file and use it as the working context:
        \(fileURL.path)
        """
    }

    private func llmEmbeddedMarkdownPrompt(for fileURL: URL, markdown: String) -> String {
        return """
        Use this Markdown document as the working context.

        The local path is included only as a reference. Do not rely on opening it to read the document contents.

        File name: \(fileURL.lastPathComponent)
        Local path: \(fileURL.path)

        Markdown content:
        ````markdown
        \(markdown)
        ````
        """
    }

    // MARK: - Open With

    private func currentEditorCandidates() -> [EditorCandidate] {
        if let currentFileURL { return editorCandidates(for: currentFileURL) }
        return isPendingNewDocument ? OpenTargetCatalog.markdownEditorCandidates() : []
    }

    func editorCandidates(for fileURL: URL) -> [EditorCandidate] {
        OpenTargetCatalog.editorCandidates(for: fileURL)
    }

    func resolveDefaultEditor(among candidates: [EditorCandidate]) -> EditorCandidate? {
        OpenTargetCatalog.resolveDefaultEditor(among: candidates)
    }

    func displayName(for appURL: URL) -> String {
        OpenTargetCatalog.displayName(for: appURL)
    }

    func sameEditor(_ lhs: EditorCandidate, _ rhs: EditorCandidate) -> Bool {
        OpenTargetCatalog.sameEditor(lhs, rhs)
    }

    func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// Opens the document in the chosen editor for this one hand-off. The
    /// default the toolbar's primary button uses is changed in Settings only.
    @objc private func pickEditor(_ sender: NSMenuItem) {
        guard let candidate = sender.representedObject as? EditorCandidate else { return }
        launchCurrentDocument(with: candidate.url)
    }

    func launchCurrentDocument(with appURL: URL) {
        selected?.prepareHandoff { [weak self] url, _ in self?.launch(url, with: appURL) }
    }

    func launch(_ fileURL: URL, with appURL: URL) {
        NSWorkspace.shared.open(
            [fileURL],
            withApplicationAt: appURL,
            configuration: NSWorkspace.OpenConfiguration()
        ) { [weak self] _, error in
            if let error { self?.showOpenFailure(appURL, error: error) }
        }
    }
}
