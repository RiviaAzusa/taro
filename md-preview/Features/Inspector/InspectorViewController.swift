//
//  InspectorViewController.swift
//  md-preview
//

import Cocoa
import SwiftUI

final class InspectorViewController: NSViewController {

    private var host: NSHostingView<InspectorView>!
    private var metadata = DocumentMetadata()
    var revealTag: (String) -> Void = { _ in }
    var locateProperty: (String?) -> Void = { _ in }
    var input: FileReferences.Input? { didSet { if input != oldValue { refreshView() } } }
    var openReference: (FileReferences.Entry) -> Void = { _ in }
    private var selectedText: String?

    override func loadView() {
        host = NSHostingView(rootView: InspectorView(metadata: metadata, showsSelectionCounts: false))
        view = host
    }

    func display(metadata: DocumentMetadata) {
        self.metadata = metadata
        refreshView()
    }

    func setSelectedText(_ text: String?) {
        guard selectedText != text else { return }
        selectedText = text
        refreshView()
    }

    private func refreshView() {
        loadViewIfNeeded()
        var values = metadata
        if let selectedText, !selectedText.isEmpty {
            values.wordCount = DocumentCounts.wordCount(selectedText)
            values.characterCount = DocumentCounts.characterCount(selectedText)
        }
        host.rootView = InspectorView(
            metadata: values,
            showsSelectionCounts: selectedText.map { !$0.isEmpty } ?? false,
            revealTag: revealTag, locateProperty: locateProperty, input: input, openReference: openReference
        )
    }

    func updateFileURL(_ url: URL) {
        metadata.fileURL = url
        metadata.fileName = url.lastPathComponent
        display(metadata: metadata)
    }
}
