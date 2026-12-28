import AppKit
import Markdown
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct PreviewBlock: Sendable {
    let text: AttributedString
    let level: Int

    static func parse(_ source: String, start: Int? = nil) -> [Self] {
        let document = Document(parsing: MarkdownFrontmatter.split(source).body)
        var heading = -1
        return document.children.compactMap { block in
            let level = (block as? Heading)?.level ?? 0
            if level > 0 { heading += 1 }
            if let start, heading < start { return nil }
            let raw = block.format().trimmingCharacters(in: .whitespacesAndNewlines)
            let body = level > 0 ? String(raw.drop(while: { $0 == "#" || $0 == " " })) : raw
            var text = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(body)
            text.link = nil
            return Self(text: text, level: level)
        }
    }

    @concurrent static func read(_ file: URL, start: Int?) async -> [Self] {
        guard let source = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(source, start: start)
    }
}

struct ReferenceCard: View {
    let file: URL
    let path: String
    let blocks: [PreviewBlock]
    var image: NSImage?
    let open: (Bool) -> Void
    var edit: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.deletingPathExtension().lastPathComponent).fontWeight(.semibold)
                    Text(verbatim: path.removingPercentEncoding ?? path)
                        .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer()
                if let edit { action("Edit Link…", "pencil", edit) }
                action("Open in Current Tab", "arrow.right") { open(false) }
                if MarkdownLinkTarget.isMarkdownDocument(file) {
                    action("Open in New Tab", "plus.square.on.square") { open(true) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(12)
            } else if !blocks.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(blocks.indices, id: \.self) { index in
                            let block = blocks[index]
                            Text(block.text)
                                .font(block.level == 0 ? .system(size: 14) : .system(size: block.level == 1 ? 21 : 17, weight: .semibold))
                                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                }
            } else {
                VStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 48, height: 48)
                    Text(verbatim: file.lastPathComponent).lineLimit(1)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: symbol).frame(width: 20, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(Text(title)).accessibilityLabel(Text(title))
    }
}

@MainActor
final class ReferencePreview {
    private let panel = ReferencePanel()
    private var task: Task<Void, Never>?
    private var overLink = false

    func dismiss() {
        task?.cancel()
        task = nil
        panel.dismiss()
    }

    func leave() {
        overLink = false
        if !panel.isVisible { dismiss() }
    }

    func begin(file: URL, path: String, anchor: CGRect, parent: NSWindow,
               headings: @escaping () async -> [EditorOutline.Heading],
               open: @escaping (Bool) -> Void, edit: (() -> Void)?) {
        dismiss()
        guard SettingsModel.shared.fileLinkHover != .off else { return }
        overLink = true
        task = Task { [weak self, weak parent] in
            let allowed = { SettingsModel.shared.fileLinkHover.allows(command: NSEvent.modifierFlags.contains(.command)) }
            while !allowed() {
                guard !Task.isCancelled, self?.overLink == true else { return }
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, allowed(), let parent, parent.isKeyWindow,
                  anchor.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 else { return }
            var blocks: [PreviewBlock] = []
            var image: NSImage?
            if MarkdownLinkTarget.isMarkdownDocument(file) {
                var start: Int?
                if let fragment = file.fragment?.removingPercentEncoding {
                    start = await headings().first { ($0.anchor ?? $0.id) == fragment }?.index
                }
                blocks = await PreviewBlock.read(file, start: start)
            } else if UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true {
                image = NSImage(contentsOf: file)
            }
            guard !Task.isCancelled, let self, self.overLink, allowed() else { return }
            let card = ReferenceCard(file: file, path: path, blocks: blocks, image: image, open: { [weak self] newTab in
                self?.dismiss()
                open(newTab)
            }, edit: edit.map { action in { [weak self] in self?.dismiss(); action() } })
            panel.present(card, size: CGSize(width: 398, height: blocks.isEmpty && image == nil ? 178 : 302),
                          at: anchor, parent: parent) { _ in false }
            var outside = 0
            while !Task.isCancelled && panel.isVisible {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                let point = NSEvent.mouseLocation
                outside = panel.frame.contains(point) || (overLink && anchor.contains(point) && allowed()) ? 0 : outside + 1
                if outside >= 4 || !parent.isKeyWindow { dismiss(); return }
            }
        }
    }
}
