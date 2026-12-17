import AppKit

@MainActor
enum ContextMenuPasteboard {
    static func copyText(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func copyPath(of url: URL, to pasteboard: NSPasteboard = .general) {
        copyText(url.path, to: pasteboard)
    }
}
