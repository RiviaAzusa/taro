import Cocoa
import SwiftUI

extension DocumentSession {
    func showLinkEditor(at location: [String: Any]? = nil) {
        let editor = panes.editorViewController
        guard documentWindow.attachedSheet == nil else { return }
        linkPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        linkPopover = popover
        func present(_ selection: EditorViewController.LinkSelection, keepFocus: Bool) {
            guard editor.view.window != nil, canFormatMarkdown, linkPopover === popover else { return }
            popover.animates = !keepFocus
            let host = NSHostingController(rootView: LinkFormatPopover(text: selection.text, url: selection.href ?? "",
                keepEditorFocus: keepFocus, file: self.currentFileURL, root: self.projectRootURL, headings: { [weak editor] target in
                    await editor?.linkHeadings(in: target) ?? []
                }, cancel: { [weak self, weak editor] in
                    self?.linkPopover?.close()
                    self?.linkPopover = nil
                    editor?.focusEditor()
                }, save: { [weak self, weak editor] text, url in
                    self?.linkPopover?.close()
                    self?.linkPopover = nil
                    editor?.insertLink(text: text, url: url, at: selection)
                }))
            host.sizingOptions = .preferredContentSize
            popover.contentViewController = host
            editor.showLinkPopover(popover, at: selection.rect)
        }

        editor.fetchLinkSelection(at: location) { [weak self, weak editor] selection in
            guard let self, let editor, let selection, self.canFormatMarkdown, self.linkPopover === popover else { return }
            if location == nil, selection.href == nil,
               let url = MarkdownLinkTarget.webAddress(forSelection: selection.text) {
                editor.insertLink(text: selection.text, url: url, at: selection) { updated in
                    present(updated, keepFocus: true)
                }
            } else {
                present(selection, keepFocus: false)
            }
        }
    }
}

private struct LinkFormatPopover: View {
    @State var text: String
    @State var url: String
    let keepEditorFocus: Bool
    @State private var ready = false
    @State private var keyMonitor: Any?
    let file: URL?
    let root: URL?
    let headings: (URL) async -> [EditorOutline.Heading]
    @State private var choices = ReferenceChoices()
    @State private var accepted: String?
    private enum Field { case text, address }
    @FocusState private var focused: Field?
    let cancel: () -> Void
    let save: (String, String) -> Void

    private var destination: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { EditorViewController.validLink(destination) }

    var body: some View {
        VStack(spacing: 10) {
            Text("Link").font(.system(size: 11)).foregroundStyle(.secondary)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Text:").foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    TextField("Display text (optional)", text: $text)
                        .focused($focused, equals: .text)
                        .accessibilityLabel("Display text")
                }
                GridRow {
                    Text("URL:").foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    TextField("https://example.com", text: $url).accessibilityLabel("URL")
                        .focused($focused, equals: .address)
                }
            }
            .textFieldStyle(.plain)
            if !choices.items.isEmpty {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(choices.items.indices, id: \.self) { index in
                                let item = choices.items[index]
                                Button { choices.choose(item) } label: {
                                    Text(verbatim: item.anchor.isEmpty ? (item.path.removingPercentEncoding ?? item.path) : item.title)
                                        .lineLimit(1).truncationMode(.middle)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(5)
                                        .background(.tint.opacity(index == choices.selected ? 0.18 : 0),
                                                    in: RoundedRectangle(cornerRadius: 5))
                                }
                                .buttonStyle(.plain).id(index)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(choices.items.count, 5)) * 28)
                    .onChange(of: choices.selected) { _, index in reader.scrollTo(index) }
                }
            }
            if !destination.isEmpty && !canSave {
                Text(NSLocalizedString("Enter an HTTP(S) URL, relative path or heading anchor.", comment: "Invalid link"))
                    .foregroundStyle(.red)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(text, destination) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(width: 320)
        .disabled(keepEditorFocus && !ready)
        .onAppear {
            if keepEditorFocus {
                DispatchQueue.main.async { ready = true }
            } else {
                focused = text.isEmpty ? .text : .address
            }
            choices.choose = { item in
                accepted = item.path + item.anchor
                url = item.path + item.anchor
                if text.isEmpty { text = item.file.deletingPathExtension().lastPathComponent }
                choices.items = []
                focused = .address
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let handled = MainActor.assumeIsolated {
                    if focused == .address { return choices.handle(event) }
                    if keepEditorFocus && focused == nil {
                        cancel()
                        return event.keyCode == 53
                    }
                    return false
                }
                return handled ? nil : event
            }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            choices.choose = { _ in }
            keyMonitor = nil
        }
        .task(id: destination) {
            guard let file, destination != accepted, !destination.isEmpty, !destination.contains(":") else {
                choices.clear()
                return
            }
            choices.search(destination.removingPercentEncoding ?? destination, from: file,
                           root: root ?? file.deletingLastPathComponent(), headings: headings)
        }
    }
}
