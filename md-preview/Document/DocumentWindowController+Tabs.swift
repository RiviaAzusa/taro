import AppKit

extension DocumentWindowController {
    private var bar: DocumentTabBar { accessory.bar }
    var sessions: [DocumentSession] { members.compactMap(\.session) }
    var count: Int { sessions.count }
    var canToggle: Bool { store.paths.isEmpty && count == 1 }
    var tabs: [DocumentTab] { store.paths.map(DocumentTab.pinned) + sessions.map(\.tabID).filter { !$0.isPinned } }

    func configureTabs() {
        mainSplit.navigator.onTrashHistoryChange = { [weak self] in self?.closedTabs.interrupt() }
        bar.create = { [weak self] in self?.selected?.newDocumentTab(nil) }
        bar.select = { [weak self] in self?.select($0) }
        bar.commitDrag = { [weak self] in self?.move($0, to: $1) }
        bar.perform = { [weak self] in self?.perform($1, on: $0) }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: PinnedTabsStore.changed, object: nil)
    }

    func add(_ session: DocumentSession) {
        if !sessions.contains(where: { $0 === session }) {
            members.append(Member(session: session))
            session.host = self
        }
        activate(session)
    }

    func activate(_ session: DocumentSession, automatic: Bool = false) {
        guard sessions.contains(where: { $0 === session }) else { return }
        previewFile(nil)
        guard selected !== session else { refresh(); return }
        guard documentWindow.attachedSheet == nil else { return }

        if !automatic && !installingClosedTab { closedTabs.navigated(to: session.currentFileURL) }
        let browsingFiles = documentWindow.firstResponder is NavigatorOutlineView
        if let previous = selected {
            previous.lastTabResponder = documentWindow.firstResponder as? NSView
            previous.toolbarQuery = searchField?.stringValue ?? previous.toolbarQuery
            previous.linkPopover?.close()
            documentWindow.makeFirstResponder(nil)
        }
        selected = session
        mainSplit.show(session.panes)
        documentWindow.title = session.title
        documentWindow.isDocumentEdited = session.hasUnsavedEditorChanges
        session.updateWindowSubtitle()
        if isToolbarAttached {
            syncSidebarToolbarState()
            refreshInspectorToggleItem()
            updateNavigationItem()
            refreshOpenTargets()
            updateEditToolbarItem()
        } else {
            attachToolbarIfNeeded()
        }
        bindSearchField()
        refresh()
        if browsingFiles {
            session.shouldFocusEditor = false
            session.panes.focusSidebarRows()
        } else if let responder = session.lastTabResponder, responder.window === documentWindow {
            documentWindow.makeFirstResponder(responder)
        } else if session.canChangeEditorMode {
            session.panes.editorViewController.focusEditor()
        }
    }

    @objc func refresh() {
        guard let selected, let window else { return }
        let local = sessions.map { ($0.tabID, $0) }
        let owners = Dictionary(local, uniquingKeysWith: { first, _ in first })
        let order = store.paths.map(DocumentTab.pinned) + local.map { $0.0 }.filter { !$0.isPinned }
        let items = order.map { id -> DocumentTabBar.Item in
            let owner = owners[id]
            if case .pinned(let path) = id {
                return .init(id: id, title: (path as NSString).lastPathComponent,
                             edited: owner?.hasUnsavedEditorChanges == true, canPin: true)
            }
            return .init(id: id, title: owner?.title ?? "",
                         edited: owner?.hasUnsavedEditorChanges == true, canPin: owner?.currentFileURL != nil)
        }
        bar.canDetach = count > 1
        bar.show(items, selected: selected.tabID, alwaysVisible: alwaysVisible)
        accessory.install(in: window)
        bar.updateTheme()
    }

    func select(_ id: DocumentTab) {
        switch id {
        case .pinned(let path):
            let url = URL(fileURLWithPath: path)
            guard PinnedTabsStore.canPin(url) else { store.remove(url); return }
            if let existing = DocumentSession.openController(for: url) { existing.focusTab() }
            else { selected?.openInNewTab(url) }
        case .regular:
            sessions.first { $0.tabID == id }?.focusTab()
        }
    }

    func cycle(_ offset: Int) {
        let order = tabs
        guard let selected, let index = order.firstIndex(of: selected.tabID) else { return }
        select(order[(index + offset + order.count) % order.count])
    }

    private func move(_ id: DocumentTab, to destination: DocumentTabBar.Destination) {
        guard tabs.contains(id) else { return }
        let local = sessions.first { $0.tabID == id }
        switch destination {
        case .pinned(let index):
            if case .pinned(let path) = id {
                store.pin(URL(fileURLWithPath: path), at: index)
            } else if let url = local?.currentFileURL {
                store.pin(url, at: index)
            }
        case .regular(let index):
            if let local {
                placeRegular(local, at: index)
                if local.tabID.isPinned, let url = local.currentFileURL { store.remove(url) }
                refresh()
            } else if case .pinned(let path) = id {
                let url = URL(fileURLWithPath: path)
                store.unpin(url) { ready in openForUnpin(url, at: index, ready: ready) }
            }
        }
    }

    private func placeRegular(_ session: DocumentSession, at index: Int) {
        guard let from = members.firstIndex(where: { $0.session === session }) else { return }
        let member = members.remove(at: from)
        let slots = members.indices.filter { members[$0].session?.tabID.isPinned == false }
        members.insert(member, at: slots.dropFirst(index).first ?? members.endIndex)
    }

    private func openForUnpin(_ url: URL, at index: Int, ready: @escaping @MainActor () -> Void) {
        if let existing = DocumentSession.openController(for: url) {
            existing.focusTab()
            return
        }
        guard let documents = NSDocumentController.shared as? MarkdownDocumentController else { return }
        let placements = documents.openPlacements
        let request = placements.enqueue(url: url, strategy: .newTab, host: documentWindow)
        documents.openDocument(withContentsOf: url, display: true) { [weak self] document, alreadyOpen, error in
            defer { placements.finish(request) }
            guard let self else { return }
            if let error {
                NSAlert(error: error).beginSheetModal(for: self.documentWindow)
                return
            }
            guard let document = document as? MarkdownDocument else { return }
            if document.session == nil || alreadyOpen { document.showWindows() }
            guard let session = document.session, session.host === self, sessions.contains(where: { $0 === session }),
                  session.tabID == .pinned(url.persistedPath) else { return }
            self.placeRegular(session, at: index)
            ready()
        }
    }

    private func neighbor(of controller: DocumentSession) -> DocumentSession? {
        if let source = controller.linkSource, sessions.contains(where: { $0 === source }) { return source }
        let order = tabs
        guard let index = order.firstIndex(of: controller.tabID) else { return nil }
        let candidates = sessions.filter { $0 !== controller }
        for id in order.dropFirst(index + 1) + order.prefix(index).reversed() {
            if let next = candidates.first(where: { $0.tabID == id }) { return next }
        }
        return candidates.first
    }

    func remove(_ session: DocumentSession) {
        if selected === session, let next = neighbor(of: session) { activate(next, automatic: true) }
        members.removeAll { $0.session == nil || $0.session === session }
        if members.isEmpty {
            selected = nil
            close()
        } else {
            refresh()
        }
    }

    func closeCurrent() {
        guard let selected else { return }
        switch selected.tabID.closeAction(in: tabs) {
        case .select(let id): select(id)
        case .closeWindow: closeWindow()
        case .closeTab: close(.tabs([selected.tabID]), single: true)
        }
    }

    func closeWindow() {
        guard let selected else { return }
        let ordered = [selected] + sessions.filter { $0 !== selected }
        close(.window(ordered.map(\.sessionID)))
    }

    private func close(_ request: TabCloseSequence.Request, single: Bool = false, redo: Bool = false) {
        closer.start(request, members: { [weak self] in self?.sessions ?? [] },
                     confirm: { [weak self] owner, completion in
            owner.focusTab()
            guard self?.selected === owner, owner.documentWindow.attachedSheet == nil else {
                completion(false)
                return
            }
            owner.requestEndEditing { [weak owner] success in
                // A completed sheet can still be attached during AppKit's callback.
                if owner?.documentWindow.attachedSheet != nil { DispatchQueue.main.async { completion(success) } }
                else { completion(success) }
            }
        }, close: { [weak self] owner, unpin in
            guard let self, owner.host === self else { return }
            if single, let url = owner.currentFileURL, let index = self.tabs.firstIndex(of: owner.tabID) {
                let slot = unpin ? index : index - self.store.paths.count
                self.closedTabs.closed(.init(url: url.standardizedFileURL, index: slot, pinned: unpin,
                                             state: owner.historyEntry(for: url)),
                                       redoing: redo ? owner.sessionID : nil)
            } else {
                self.closedTabs.interrupt()
            }
            if unpin, let file = owner.currentFileURL { self.store.remove(file) }
            owner.markdownDocument?.close()
        })
    }

    var canReopenTab: Bool {
        closedTabs.latest != nil && !openingClosedTab && !closer.running && documentWindow.attachedSheet == nil
            && selected?.panes.editorViewController.isComposing == false
    }

    func handlesTabHistory(redo: Bool) -> Bool {
        guard documentWindow.attachedSheet == nil, !mainSplit.isPreviewing,
              !(documentWindow.firstResponder is NSTextView),
              selected?.panes.editorViewController.isComposing == false else { return false }
        if redo { return closedTabs.redoSession != nil && closedTabs.redoSession == selected?.sessionID }
        return closedTabs.canUndo
    }

    func performTabHistory(redo: Bool) {
        guard handlesTabHistory(redo: redo), !openingClosedTab, !closer.running else { return }
        if redo, let selected {
            close(.tabs([selected.tabID]), single: true, redo: true)
        } else {
            reopenTab(undo: true)
        }
    }

    func reopenTab(undo: Bool = false) {
        guard canReopenTab, let documents = NSDocumentController.shared as? MarkdownDocumentController else { return }
        while let entry = closedTabs.latest, !undo || closedTabs.canUndo {
            let url = entry.url
            guard PinnedTabsStore.canPin(url), DocumentSession.openController(for: url) == nil else {
                closedTabs.discardLatest()
                continue
            }
            openingClosedTab = true
            let revision = closedTabs.revision
            documents.openDocument(withContentsOf: url, display: false) { [weak self] document, alreadyOpen, error in
                defer { self?.openingClosedTab = false }
                guard let self, self.closedTabs.revision == revision, self.window?.isVisible == true,
                      self.documentWindow.attachedSheet == nil, !self.closer.running else {
                    if !alreadyOpen, let file = document as? MarkdownDocument, file.session == nil { file.close() }
                    return
                }
                if let error {
                    self.closedTabs.discardLatest()
                    NSAlert(error: error).beginSheetModal(for: self.documentWindow)
                    return
                }
                guard !alreadyOpen, let file = document as? MarkdownDocument, file.session == nil else {
                    self.closedTabs.discardLatest()
                    return
                }
                let placements = documents.openPlacements
                let request = placements.enqueue(url: url, strategy: .newTab, host: self.documentWindow)
                defer { placements.finish(request) }
                self.installingClosedTab = true
                defer { self.installingClosedTab = false }
                file.showWindows()
                guard let session = file.session, session.host === self else { return }
                self.closedTabs.reopened(session: session.sessionID, undo: undo)
                if entry.pinned { self.store.pin(url, at: entry.index) }
                else { self.placeRegular(session, at: entry.index) }
                if let state = entry.state {
                    session.panes.prepareToScrollAfterNavigation(to: .history(state))
                }
                self.refresh()
            }
            return
        }
        NSSound.beep()
    }

    private func perform(_ action: DocumentTabBar.Action, on id: DocumentTab) {
        guard tabs.contains(id) else { return }
        let local = sessions.first { $0.tabID == id }
        switch action {
        case .reveal:
            let url: URL?
            if case .pinned(let path) = id { url = URL(fileURLWithPath: path) }
            else { url = local?.currentFileURL }
            guard let url else { return }
            selectFilesMode(nil)
            mainSplit.navigator.revealFile(url)
        case .pin:
            if let url = local?.currentFileURL { store.toggle(url) }
        case .unpin:
            if case .pinned(let path) = id { store.remove(URL(fileURLWithPath: path)) }
        case .close:
            if case .pinned(let path) = id {
                let url = URL(fileURLWithPath: path)
                if let owner = DocumentSession.openController(for: url) { owner.host.close(.tabs([id]), single: true) }
                else if let index = store.paths.firstIndex(of: path) {
                    closedTabs.closed(.init(url: url, index: index, pinned: true, state: nil))
                    store.remove(url)
                }
            } else { close(.tabs([id]), single: true) }
        case .others, .right:
            let ids = id.others(in: tabs, rightOnly: action == .right)
            close(.tabs(ids))
        case .detach:
            guard let local, count > 1, documentWindow.attachedSheet == nil else { return }
            let frame = documentWindow.frame.offsetBy(dx: 24, dy: -24)
            remove(local)
            let destination = DocumentWindowController()
            destination.add(local)
            destination.documentWindow.setFrame(frame, display: false)
            local.focusTab()
        }
    }
}
