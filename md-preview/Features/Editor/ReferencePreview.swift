import AppKit
import Markdown
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct PreviewTheme: Sendable {
    let page: Color
    let text: Color
    let link: Color
    let code: Color
    let face: DocumentFontSetting

    init(colors: ThemeColorsSetting = .init(), scheme: ThemeColorScheme = .light,
         face: DocumentFontSetting = .system, surface: ThemeSurfaceSetting = .init()) {
        func color(_ slot: ThemeColorSlot) -> NSColor {
            colors.color(slot, scheme) ?? ThemeColorsSetting.defaultColor(slot, scheme)
        }
        let base = color(.windowBackground).withAlphaComponent(1)
        let lift = surface.usesGlassBackdrop ? 0.03 : 0.04
        page = Color(nsColor: base.blended(withFraction: lift, of: scheme == .dark ? .white : .black) ?? base)
        text = Color(nsColor: color(.textColor))
        link = Color(nsColor: color(.linkColor))
        code = Color(nsColor: color(.codeBlockBackground))
        self.face = face
    }
}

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

    static func content(_ source: String, start: Int? = nil, theme: PreviewTheme = .init()) -> (blocks: [Self], tags: [String]) {
        let split = MarkdownFrontmatter.split(source)
        let tags = split.format == .yaml ? MarkdownTagParser.yamlTags(split.raw ?? "").map(\.name) : []
        let document = Document(parsing: split.body)
        var heading = -1
        var result: [Self] = []
        for block in document.children {
            if block is Heading { heading += 1 }
            if let start, heading < start { continue }
            append(block, to: &result, theme: theme)
        }
        return (result, Array(tags.prefix(4)))
    }

    private static func append(_ block: any Markup, to result: inout [Self], theme: PreviewTheme,
                               marker: String? = nil, depth: Int = 0, quote: Bool = false) {
        if block is BlockQuote {
            for (index, child) in block.children.enumerated() {
                append(child, to: &result, theme: theme, marker: index == 0 ? marker : nil, depth: depth, quote: true)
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
                    append(child, to: &result, theme: theme, marker: offset == 0 ? bullet : nil, depth: depth + 1, quote: quote)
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
                    text[range].foregroundColor = theme.link
                }
            }
            for run in Array(text.runs) {
                if run.link != nil { text[run.range].foregroundColor = theme.link }
                if run.inlinePresentationIntent?.contains(.code) == true {
                    text[run.range].font = Font.system(size: 11.5, design: .monospaced)
                    text[run.range].backgroundColor = theme.code
                }
            }
            text.link = nil
        }
        result.append(Self(text: text, level: level, marker: marker, depth: depth, isCode: block is CodeBlock,
                           isQuote: quote, isDivider: block is ThematicBreak))
    }

    @concurrent static func read(_ file: URL, start: Int?, theme: PreviewTheme) async -> (blocks: [Self], tags: [String]) {
        guard let source = try? String(contentsOf: file, encoding: .utf8) else { return ([], []) }
        return content(source, start: start, theme: theme)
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
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovered ? .primary : .secondary)
        .background(.primary.opacity(hovered ? 0.08 : 0), in: Circle())
        .onHover { hovered = $0 }
        .help(Text(title)).accessibilityLabel(Text(title))
    }
}

struct ReferenceCard: View {
    let file: URL
    let path: String
    let blocks: [PreviewBlock]
    var theme: PreviewTheme = .init()
    var tags: [String] = []
    var section: String?
    var image: NSImage?
    let open: (Bool) -> Void
    var edit: (() -> Void)?
    @State private var moreAbove = false
    @State private var moreBelow = false
    private static let inset = EdgeInsets(top: 4, leading: 18, bottom: 18, trailing: 18)

    var size: CGSize {
        let width: CGFloat = 396
        let measured = NSHostingView(rootView: VStack(spacing: 0) {
            header
            if let image {
                let inset = Self.inset
                let scale = min(1, (width - inset.leading - inset.trailing) / max(1, image.size.width))
                Color.clear.frame(height: min(270, inset.top + inset.bottom + image.size.height * scale))
            } else if blocks.isEmpty {
                Color.clear.frame(height: 105)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(blocks.indices.prefix(16), id: \.self) { row($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Self.inset)
            }
        }.frame(width: width).fixedSize(horizontal: false, vertical: true))
        return CGSize(width: width, height: min(330, max(148, ceil(measured.fittingSize.height))))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8)).padding(Self.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !blocks.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(blocks.indices, id: \.self) { row($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Self.inset)
                }
                .textSelection(.enabled)
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: [Bool].self) { geometry in
                    [geometry.visibleRect.minY > 1, geometry.visibleRect.maxY + 1 < geometry.contentSize.height]
                } action: { _, more in (moreAbove, moreBelow) = (more[0], more[1]) }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [moreAbove ? .clear : .black, .black],
                                       startPoint: .top, endPoint: .bottom).frame(height: 16)
                        Color.black
                        LinearGradient(colors: [.black, moreBelow ? .clear : .black],
                                       startPoint: .top, endPoint: .bottom).frame(height: 28)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 48, height: 48)
                    Text(verbatim: file.lastPathComponent).lineLimit(1)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(theme.text)
        .background(theme.page.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: ReferencePanel.pageRadius))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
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
                    if let section { pill("# " + section, color: theme.link) }
                    ForEach(tags.indices, id: \.self) { pill(tags[$0], color: theme.text.opacity(0.65)) }
                }
            }
        }
        .lineLimit(1)
        .padding(EdgeInsets(top: 13, leading: 18, bottom: 9, trailing: 12))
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
                    .foregroundStyle(theme.text.opacity(block.isQuote ? 0.7 : 1))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(block.isCode ? 9 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(block.isCode ? theme.code : Color.clear, in: RoundedRectangle(cornerRadius: 7))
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
        case 0: return theme.face.font(size: 12.5)
        case 1: return theme.face.font(size: 18).weight(.semibold)
        case 2: return theme.face.font(size: 15.5).weight(.semibold)
        default: return theme.face.font(size: 13.5).weight(.semibold)
        }
    }
}

struct PreviewHover {
    let anchor: CGRect
    let panel: CGRect

    func contains(_ point: CGPoint) -> Bool {
        if panel.contains(point) || anchor.insetBy(dx: -5, dy: -4).contains(point) { return true }
        let edge = panel.midY < anchor.midY ? panel.maxY : panel.minY
        let distance = edge - anchor.midY
        guard distance != 0 else { return false }
        let t = (point.y - anchor.midY) / distance
        guard (0...1).contains(t) else { return false }
        let left = anchor.minX + t * (panel.minX - anchor.minX)
        let right = anchor.maxX + t * (panel.maxX - anchor.maxX)
        return point.x >= left - 10 && point.x <= right + 10
    }

    func canSwitch(to target: CGRect, at point: CGPoint) -> Bool {
        target != anchor && target.contains(point) && !panel.contains(point)
    }
}

@MainActor
final class ReferencePreview {
    private let panel = ReferencePanel(style: .page)
    private var pending: Task<Void, Never>?
    private var tracking: Task<Void, Never>?
    private var current: CGRect?
    private var candidate: CGRect?

    func dismiss() {
        leave()
        tracking?.cancel()
        tracking = nil
        current = nil
        panel.dismiss()
    }

    func leave() {
        pending?.cancel()
        pending = nil
        candidate = nil
    }

    private func track(anchor: CGRect, parent: NSWindow) {
        current = anchor
        tracking?.cancel()
        tracking = Task { [weak self, weak parent] in
            var outside: ContinuousClock.Instant?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled, let self, let parent else { return }
                guard panel.isVisible, parent.isKeyWindow || panel.isKeyWindow else { dismiss(); return }
                let hover = PreviewHover(anchor: anchor, panel: panel.frame)
                let point = NSEvent.mouseLocation
                if panel.frame.contains(point) { leave() }
                if hover.contains(point) || candidate?.contains(point) == true ||
                    (panel.isKeyWindow && NSEvent.pressedMouseButtons != 0) {
                    outside = nil
                } else if let outside {
                    if outside.duration(to: .now) >= .milliseconds(300) { dismiss(); return }
                } else {
                    outside = .now
                }
            }
        }
    }

    func begin(file: URL, path: String, anchor: CGRect, parent: NSWindow,
               headings: @escaping () async -> [EditorOutline.Heading],
               open: @escaping (Bool) -> Void, edit: (() -> Void)?) {
        leave()
        guard current != anchor, SettingsModel.shared.fileLinkHover != .off else { return }
        let switching = panel.isVisible
        candidate = anchor
        pending = Task { [weak self, weak parent] in
            let allowed = { SettingsModel.shared.fileLinkHover.allows(command: NSEvent.modifierFlags.contains(.command)) }
            defer { if !Task.isCancelled { self?.candidate = nil } }
            while !allowed() {
                guard !Task.isCancelled, self != nil else { return }
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(switching ? 280 : 350))
            guard !Task.isCancelled, allowed(), let parent, parent.isKeyWindow || self?.panel.isKeyWindow == true,
                  anchor.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 else { return }
            let settings = SettingsModel.shared
            let dark = parent.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let theme = PreviewTheme(colors: settings.themeColors, scheme: dark ? .dark : .light,
                                     face: settings.documentFont, surface: settings.themeSurface)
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
                (blocks, tags) = await PreviewBlock.read(file, start: start, theme: theme)
            } else if UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true {
                image = NSImage(contentsOf: file)
            }
            guard !Task.isCancelled, let self, allowed(), parent.isKeyWindow || panel.isKeyWindow,
                  anchor.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 else { return }
            if let current, !PreviewHover(anchor: current, panel: panel.frame)
                .canSwitch(to: anchor, at: NSEvent.mouseLocation) { return }
            let card = ReferenceCard(file: file, path: path, blocks: blocks, theme: theme, tags: tags, section: section, image: image,
                                     open: { [weak self] newTab in
                self?.dismiss()
                open(newTab)
            }, edit: edit.map { action in { [weak self] in self?.dismiss(); action() } })
            panel.present(card, size: card.size, at: anchor, parent: parent, animated: true) { _ in false }
            panel.onDismiss = { [weak self] in self?.dismiss() }
            track(anchor: anchor, parent: parent)
        }
    }
}
