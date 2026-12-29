import Cocoa

extension DocumentWindowController {
    func makeSidebarModeItem() -> NSToolbarItem {
        SidebarToolbar.makeItem(target: self,
                                toggle: #selector(toggleSidebarFromMenu(_:)),
                                outline: #selector(selectOutlineMode(_:)),
                                files: #selector(selectFilesMode(_:)),
                                search: #selector(searchProject(_:)),
                                tags: #selector(showTags(_:)))
    }

    func syncSidebarToolbarState() {
        guard let toolbar = documentWindow.toolbar,
              let item = toolbar.items.first(where: { $0.itemIdentifier == .sidebarMode }) else { return }
        // AppKit clips ordinary items before the tracking separator on collapse.
        let navigational = !mainSplit.isSidebarVisible
        if item.isNavigational != navigational { item.isNavigational = navigational }
    }

    var sidebarMenuState: (sidebarVisible: Bool, mode: SidebarViewController.Mode) {
        let panes = selected?.panes
        return (panes?.isSidebarVisible ?? false, panes?.sidebarMode ?? .outline)
    }

    @objc func toggleSidebarFromMenu(_ sender: Any?) {
        mainSplit.toggleSidebar()
    }

    @objc func selectOutlineMode(_ sender: Any?) {
        selectSidebarMode(.outline, sender: sender)
    }

    @objc func selectFilesMode(_ sender: Any?) {
        selectSidebarMode(.files, sender: sender)
    }

    @objc func searchProject(_ sender: Any?) {
        selectSidebarMode(.search, sender: sender)
    }

    @objc func showTags(_ sender: Any?) {
        selectSidebarMode(.tags, sender: sender)
    }

    func revealTag(_ name: String) {
        showTags(nil)
        mainSplit.navigator.tagsView.select(name)
    }

    private func selectSidebarMode(_ mode: SidebarViewController.Mode, sender: Any?) {
        guard let panes = selected?.panes else { return }
        let keyboard = sender is NSMenuItem && NSApp.currentEvent?.type == .keyDown
        if keyboard, panes.isSidebarVisible, panes.sidebarMode == mode,
           let rows = window?.firstResponder as? PersistentOutlineView,
           rows.isDescendant(of: panes.sidebarViewController.view) {
            rows.returnToDocument?()
            return
        }
        if mode != .files { previewFile(nil) }
        panes.setSidebarMode(mode)
        SidebarVisibility.write(false)
        panes.showSidebar()
        if keyboard || mode == .search { panes.focusSidebarRows() }
    }

    /// Shows the file tree with the open file's row expanded to and in view.
    func revealOpenFileInNavigator() {
        previewFile(nil)
        selectFilesMode(nil)
        selected?.panes.revealOpenFileInNavigator()
    }
}
