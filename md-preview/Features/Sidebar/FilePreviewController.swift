import AppKit
import QuickLookUI

/// A temporary view of a workspace file. The document session stays with its tab.
final class FilePreviewController: NSViewController {
    var onReturn: (() -> Void)?
    var onOpen: ((URL) -> Void)?
    private(set) var fileURL: URL?
    private let name = NSTextField(labelWithString: "")
    private let openButton = NSButton()
    private var preview: QLPreviewView?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))
        let back = NSButton(image: NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: nil)!,
                            target: self, action: #selector(returnToDocument))
        let label = NSLocalizedString("Return to Document", comment: "Leave inline file preview")
        back.toolTip = label + " (Esc)"
        back.setAccessibilityLabel(label)
        name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.alignment = .center
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        openButton.target = self
        openButton.action = #selector(openFile)
        openButton.bezelStyle = .rounded
        let header = NSStackView(views: [back, name, openButton])
        header.orientation = .horizontal
        header.spacing = 10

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
        for child in [header, body] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    func show(_ url: URL) {
        loadViewIfNeeded()
        fileURL = url
        name.stringValue = url.lastPathComponent
        name.toolTip = url.path
        if let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
            let title = FileManager.default.displayName(atPath: app.path)
            openButton.title = String(format: NSLocalizedString("Open in %@", comment: "Open file"), title)
        } else {
            openButton.title = NSLocalizedString("Open with Default Application", comment: "Open file")
        }
        preview?.previewItem = url as NSURL
    }

    func close() {
        preview?.close()
        preview = nil
        fileURL = nil
    }

    @objc private func returnToDocument() { onReturn?() }
    @objc private func openFile() {
        if let fileURL { onOpen?(fileURL) }
    }
}
