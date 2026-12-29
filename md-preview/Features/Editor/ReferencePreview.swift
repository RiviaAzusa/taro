import AppKit
import Markdown
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct PreviewBlock: Sendable {
    let text: AttributedString
    let level: Int
    let marker: String?
    let depth: Int
    let isCode: Bool
    let isQuote: Bool
    let isDivider: Bool

    static func parse(_ source: String, start: Int? = nil) -> [Self] {
        content(source, start: start).blocks
    }

    static func content(_ source: String, start: Int? = nil) -> (blocks: [Self], tags: [String]) {
        let split = MarkdownFrontmatter.split(source)
        let tags = split.format == .yaml ? MarkdownTagParser.yamlTags(split.raw ?? "").map(\.name) : []
        let document = Document(parsing: split.body)
        var heading = -1
        var result: [Self] = []
        for block in document.children {
            if block is Heading { heading += 1 }
            if let start, heading < start { continue }
            append(block, to: &result)
        }
        return (result, Array(tags.prefix(4)))
    }

    private static func append(_ block: any Markup, to result: inout [Self],
                               marker: String? = nil, depth: Int = 0, quote: Bool = false) {
        if block is BlockQuote {
            for (index, child) in block.children.enumerated() {
                append(child, to: &result, marker: index == 0 ? marker : nil, depth: depth, quote: true)
            }
            return
        }
        if let list = block as? any ListItemContainer {
            let first = (list as? OrderedList)?.startIndex
            for (index, item) in list.listItems.enumerated() {
                let bullet: String
                switch item.checkbox {
                case .checked: bullet = "☑"
                case .unchecked: bullet = "☐"
                case nil: bullet = first.map { "\($0 + UInt(index))." } ?? "•"
                }
                for (offset, child) in item.children.enumerated() {
                    append(child, to: &result, marker: offset == 0 ? bullet : nil, depth: depth + 1, quote: quote)
                }
            }
            return
        }

        let level = (block as? Heading)?.level ?? 0
        var text: AttributedString
        if let code = block as? CodeBlock {
            text = AttributedString(code.code.trimmingCharacters(in: .newlines))
        } else if block is ThematicBreak {
            text = AttributedString()
        } else {
            let raw = block.detachedFromParent.format().trimmingCharacters(in: .whitespacesAndNewlines)
            let body = level > 0 ? String(raw.drop(while: { $0 == "#" || $0 == " " })) : raw
            text = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnly)))
                ?? AttributedString(body)
            let plain = String(text.characters)
            for match in plain.matches(of: /(?i)https?:\/\/[^\s<>]+/) {
                if let range = Range(match.range, in: text) {
                    text[range].foregroundColor = Color.accentColor
                }
            }
            for run in Array(text.runs) {
                if run.link != nil { text[run.range].foregroundColor = Color.accentColor }
                if run.inlinePresentationIntent?.contains(.code) == true {
                    text[run.range].font = Font.system(size: 11.5, design: .monospaced)
                    text[run.range].backgroundColor = Color.primary.opacity(0.065)
                }
            }
            text.link = nil
        }
        result.append(Self(text: text, level: level, marker: marker, depth: depth, isCode: block is CodeBlock,
                           isQuote: quote, isDivider: block is ThematicBreak))
    }

    @concurrent static func read(_ file: URL, start: Int?) async -> (blocks: [Self], tags: [String]) {
        guard let source = try? String(contentsOf: file, encoding: .utf8) else { return ([], []) }
        return content(source, start: start)
    }
}

private struct PreviewAction: View {
    let title: LocalizedStringKey
    let symbol: String
    let perform: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovered ? .primary : .secondary)
        .background(.primary.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
        .onHover { hovered = $0 }
        .help(Text(title)).accessibilityLabel(Text(title))
    }
}

struct ReferenceCard: View {
    let file: URL
    let path: String
    let blocks: [PreviewBlock]
    var tags: [String] = []
    var section: String?
    var image: NSImage?
    let open: (Bool) -> Void
    var edit: (() -> Void)?
    @State private var moreBelow = false
    @Environment(\.colorScheme) private var colorScheme

    private var surface: Color {
        let scheme: ThemeColorScheme = colorScheme == .dark ? .dark : .light
        let base = NSColor.windowBackgroundColor
        let tint = ThemeColorsSetting.current.color(.windowBackground, scheme) ?? base
        return Color(nsColor: base.blended(withFraction: 0.28, of: tint) ?? base)
    }

    var size: CGSize {
        let width: CGFloat = 396
        let measured = NSHostingView(rootView: VStack(spacing: 0) {
            header
            Divider()
            if let image {
                Color.clear.frame(height: min(270, 24 + image.size.height * min(1, 372 / max(1, image.size.width))))
            } else if blocks.isEmpty {
                Color.clear.frame(height: 105)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(blocks.indices.prefix(16), id: \.self) { row($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }.frame(width: width).fixedSize(horizontal: false, vertical: true))
        return CGSize(width: width, height: min(330, max(148, ceil(measured.fittingSize.height))))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !blocks.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(blocks.indices, id: \.self) { row($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.visibleRect.maxY + 1 < geometry.contentSize.height
                } action: { _, value in moreBelow = value }
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, moreBelow ? .clear : .black],
                                       startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 48, height: 48)
                    Text(verbatim: file.lastPathComponent).lineLimit(1)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(surface.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: section == nil ? "doc.text" : "number")
                    .foregroundStyle(.tint).frame(width: 28, height: 28)
                    .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.deletingPathExtension().lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: breadcrumb).font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    if let edit { PreviewAction(title: "Edit Link…", symbol: "pencil", perform: edit) }
                    PreviewAction(title: "Open in Current Tab", symbol: "arrow.right") { open(false) }
                    if MarkdownLinkTarget.isMarkdownDocument(file) {
                        PreviewAction(title: "Open in New Tab", symbol: "plus.square.on.square") { open(true) }
                    }
                }.fixedSize()
            }
            if section != nil || !tags.isEmpty {
                HStack(spacing: 5) {
                    if let section { pill("# " + section, color: .accentColor) }
                    ForEach(tags.indices, id: \.self) { pill(tags[$0], color: .secondary) }
                }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.primary.opacity(0.028))
    }

    private var breadcrumb: String {
        let base = String(path.prefix { $0 != "#" })
        let decoded = base.removingPercentEncoding ?? base
        return decoded.isEmpty ? file.lastPathComponent : decoded.replacingOccurrences(of: "/", with: " › ")
    }

    private func pill(_ name: String, color: Color) -> some View {
        Text(verbatim: name).font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.1), in: Capsule())
    }

    @ViewBuilder private func row(_ index: Int) -> some View {
        let block = blocks[index]
        if block.isDivider {
            Divider().padding(.vertical, 4)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if block.depth > 0 {
                    Text(verbatim: block.marker ?? "").font(.system(size: 11))
                        .foregroundStyle(.secondary).frame(minWidth: 14, alignment: .trailing)
                }
                Text(block.text)
                    .font(previewFont(block))
                    .foregroundStyle(block.isQuote ? Color.secondary : Color.primary.opacity(0.88))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(block.isCode ? 9 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(block.isCode ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 7))
            }
            .padding(.leading, block.isQuote ? 10 : 0)
            .overlay(alignment: .leading) {
                if block.isQuote { Capsule().fill(.secondary.opacity(0.4)).frame(width: 2) }
            }
            .padding(.leading, CGFloat(min(max(block.depth - 1, 0), 6)) * 16)
            .padding(.top, index > 0 && block.level > 0 ? 7 : 0)
        }
    }

    private func previewFont(_ block: PreviewBlock) -> Font {
        if block.isCode { return .system(size: 11.5, design: .monospaced) }
        switch block.level {
        case 0: return .system(size: 12)
        case 1: return .system(size: 18, weight: .semibold)
        case 2: return .system(size: 15.5, weight: .semibold)
        default: return .system(size: 13.5, weight: .semibold)
        }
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
            var tags: [String] = []
            var section: String?
            var image: NSImage?
            if MarkdownLinkTarget.isMarkdownDocument(file) {
                var start: Int?
                if let fragment = file.fragment?.removingPercentEncoding {
                    let heading = await headings().first { ($0.anchor ?? $0.id) == fragment }
                    start = heading?.index
                    section = heading?.text ?? fragment
                }
                (blocks, tags) = await PreviewBlock.read(file, start: start)
            } else if UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true {
                image = NSImage(contentsOf: file)
            }
            guard !Task.isCancelled, let self, self.overLink, allowed() else { return }
            let card = ReferenceCard(file: file, path: path, blocks: blocks, tags: tags, section: section, image: image,
                                     open: { [weak self] newTab in
                self?.dismiss()
                open(newTab)
            }, edit: edit.map { action in { [weak self] in self?.dismiss(); action() } })
            panel.present(card, size: card.size, at: anchor, parent: parent, animated: true) { _ in false }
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
