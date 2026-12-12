import Cocoa
import Quartz

/// The tree stays first responder while Quick Look displays the selected file.
@MainActor
final class NavigatorPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isFloatingPanel = true
    }

    override func close() {
        (contentView as? QLPreviewView)?.close()
        contentView = nil
        super.close()
    }

    func displayFile(_ url: URL, draft: String?) {
        (contentView as? QLPreviewView)?.close()
        let bounds = contentView?.bounds ?? contentRect(forFrameRect: frame)
        title = url.lastPathComponent
        if let draft {
            title += " · " + NSLocalizedString("Draft preview", comment: "Quick Look of unsaved Markdown")
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = bounds
            if let text = scroll.documentView as? NSTextView {
                text.isEditable = false
                text.isRichText = false
                text.textContainerInset = NSSize(width: 18, height: 16)
                text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
                text.string = String(draft.prefix(32_768))
            }
            contentView = scroll
        } else if let quickLook = QLPreviewView(frame: bounds, style: .normal) {
            quickLook.shouldCloseWithWindow = false
            quickLook.previewItem = url as NSURL
            contentView = quickLook
        }
    }
}
