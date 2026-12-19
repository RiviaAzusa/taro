import AppKit
import QuickLookUI

/// A temporary view of a workspace file. The document session stays with its tab.
final class FilePreviewController: NSViewController {
    var onReturn: (() -> Void)?
    private(set) var fileURL: URL?
    private var preview: QLPreviewView?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))
        let body: NSView
        if let quickLook = QLPreviewView(frame: view.bounds, style: .normal) {
            quickLook.autostarts = false
            quickLook.shouldCloseWithWindow = false
            preview = quickLook
            body = quickLook
        } else {
            let message = NSTextField(labelWithString: NSLocalizedString("Preview unavailable", comment: "File preview"))
            message.alignment = .center
            body = message
        }
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(body)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    func show(_ url: URL) {
        loadViewIfNeeded()
        fileURL = url
        preview?.previewItem = url as NSURL
    }

    func close() {
        preview?.close()
        preview = nil
        fileURL = nil
    }
}
