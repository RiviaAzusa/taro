import AppKit
import SwiftUI

@MainActor
final class ReferencePanel: NSPanel {
    enum Style { case glass, page }
    private let style: Style
    var onDismiss: (() -> Void)?
    private var monitor: Any?
    private var acceptsKeys = false
    static let pageRadius: CGFloat = 20
    private var radius: CGFloat { style == .page ? Self.pageRadius : 14 }
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }

    init(style: Style = .glass) {
        self.style = style
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
    }

    func present<Content: View>(_ content: Content, size: CGSize, at anchor: CGRect, parent: NSWindow,
                                focus: Bool = false, animated: Bool = false, key: @escaping (NSEvent) -> Bool) {
        let replacing = style == .page && isVisible && self.parent === parent
        if !replacing { dismiss() }
        acceptsKeys = focus || style == .page
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        appearance = parent.effectiveAppearance
        if #available(macOS 26, *) {
            let glass = contentView as? NSGlassEffectView ?? NSGlassEffectView()
            glass.frame = host.bounds
            glass.cornerRadius = radius
            glass.contentView = host
            contentView = glass
        } else {
            let effect = NSVisualEffectView(frame: host.bounds)
            effect.material = .popover
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = radius
            effect.layer?.masksToBounds = true
            effect.addSubview(host)
            contentView = effect
        }
        let screen = parent.screen?.visibleFrame ?? parent.frame
        setFrame(SlashMenuPlacement.frame(anchor: anchor, size: size, visibleFrame: screen), display: true)
        if replacing { invalidateShadow(); return }
        let animate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = animate ? 0 : 1
        parent.addChildWindow(self, ordered: .above)
        if focus { makeKeyAndOrderFront(nil) } else { orderFront(nil) }
        if animate {
            let shift = CABasicAnimation(keyPath: "transform.translation.y")
            shift.fromValue = frame.midY > anchor.midY ? -3 : 3
            shift.toValue = 0
            shift.duration = 0.12
            shift.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentView?.layer?.add(shift, forKey: "entrance")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) {
            [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self else { return false }
                if self.style == .page {
                    if event.type == .scrollWheel { return false }
                    if event.type == .leftMouseDown && event.window === self { self.makeKey() }
                }
                guard event.window === self || event.window === self.parent else {
                    self.dismiss()
                    return false
                }
                if event.type != .keyDown {
                    if event.window !== self { self.dismiss() }
                    return false
                }
                if event.keyCode == 53 {
                    self.dismiss()
                    return true
                }
                return key(event)
            }
            return handled ? nil : event
        }
    }

    func dismiss() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        parent?.removeChildWindow(self)
        orderOut(nil)
        contentView = nil
        onDismiss?()
        onDismiss = nil
    }
}

@MainActor @Observable
final class ReferenceChoices {
    nonisolated struct Item: Sendable {
        let file: URL
        let title: String
        let path: String
        var anchor = ""
    }

    var query = ""
    var items: [Item] = []
    var selected = 0
    var choose: (Item) -> Void = { _ in }
    private var target: URL?
    private var search: Task<Void, Never>?

    @concurrent private static func rows(_ files: [URL], from file: URL) async -> [Item] {
        var result: [Item] = []
        for url in files {
            if Task.isCancelled { return [] }
            guard let path = MarkdownAssetResolution.markdownPath(for: url, from: file) else { continue }
            result.append(Item(file: url, title: url.deletingPathExtension().lastPathComponent, path: path))
        }
        return result
    }

    func clear() {
        search?.cancel()
        items = []
        target = nil
    }

    func search(_ query: String, from file: URL, root: URL,
                headings: @escaping (URL) async -> [EditorOutline.Heading]) {
        self.query = query
        search?.cancel()
        let parts = query.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 1 { target = nil }
        else if target == nil, items.indices.contains(selected) { target = items[selected].file }
        selected = 0
        items = []
        search = Task { [weak self, target] in
            let files: [URL]
            if let target { files = [target] }
            else if parts.count > 1, parts[0].isEmpty { files = [file] }
            else if parts.count > 1, let exact = FileReferences.local(String(parts[0]), base: file.deletingLastPathComponent()),
                    MarkdownLinkTarget.isMarkdownDocument(exact) { files = [exact] }
            else { files = await FileReferences.matches(root: root, query: String(parts[0])) }
            guard !Task.isCancelled else { return }
            if parts.count > 1, let fileTarget = files.first, MarkdownLinkTarget.isMarkdownDocument(fileTarget),
               let path = fileTarget == file ? "" : MarkdownAssetResolution.markdownPath(for: fileTarget, from: file) {
                let sections = await headings(fileTarget)
                guard !Task.isCancelled else { return }
                self?.target = fileTarget
                self?.items = sections.filter { parts[1].isEmpty || $0.text.localizedCaseInsensitiveContains(parts[1]) }
                    .map { Item(file: fileTarget, title: $0.text, path: path, anchor: $0.anchorLink) }
            } else {
                let rows = await Self.rows(files, from: file)
                if !Task.isCancelled { self?.items = rows }
            }
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard items.indices.contains(selected), !event.modifierFlags.contains(.command),
              (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        switch event.keyCode {
        case 125: selected = (selected + 1) % items.count
        case 126: selected = (selected + items.count - 1) % items.count
        case 36, 76: choose(items[selected])
        default: return false
        }
        return true
    }
}

struct ReferencePicker: View {
    @Bindable var model: ReferenceChoices
    var search: ((String) -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                if let search {
                    TextField("File Reference", text: $model.query)
                        .textFieldStyle(.plain).focused($focused)
                        .onChange(of: model.query) { _, value in search(value) }
                        .onAppear { focused = true }
                } else {
                    Text(model.query.isEmpty ? NSLocalizedString("File Reference", comment: "") : model.query)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .lineLimit(1).padding(.horizontal, 10).frame(height: 30)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.items.indices, id: \.self) { index in
                            let item = model.items[index]
                            Button { model.choose(item) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.anchor.isEmpty ? "doc.text" : "number")
                                        .foregroundStyle(.secondary).frame(width: 17)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: item.title).fontWeight(.medium)
                                        Text(verbatim: item.path.removingPercentEncoding ?? item.path)
                                            .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                                    }
                                    Spacer()
                                    if index == model.selected { Image(systemName: "return").foregroundStyle(.secondary) }
                                }
                                .lineLimit(1).padding(.horizontal, 10).frame(height: 42)
                                .background(.tint.opacity(index == model.selected ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(index)
                            .onHover { if $0 { model.selected = index } }
                        }
                    }
                }
                .onChange(of: model.selected) { _, index in reader.scrollTo(index) }
            }
        }
        .padding(8)
    }
}
