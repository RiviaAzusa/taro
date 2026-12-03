import AppKit
import SwiftUI

struct ShortcutsSettingsView: View {
    @ObservedObject var store: ShortcutStore = .shared
    @State private var query = ""
    @State private var filter: ShortcutSearch.Filter = .all
    @State private var tabsExpanded = false
    @State private var appearanceExpanded = false
    @State private var recording = ShortcutRecording()
    @State private var confirmReset = false

    private let rowInsets = EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
    private var hasQuery: Bool { query.contains { !$0.isWhitespace } }

    var body: some View {
        VStack(spacing: 10) {
            TextField(text: $query, prompt: Text(localized("Search shortcuts"))) {
                Text(localized("Search shortcuts"))
            }
            .textFieldStyle(.roundedBorder)

            HStack {
                Picker(localized("Shortcut Filter"), selection: $filter) {
                    ForEach(ShortcutSearch.Filter.allCases, id: \.self) { option in
                        Text(localized(option.rawValue)).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()

                Spacer()
                Button(localized("Restore All Defaults")) {
                    recording.cancel()
                    confirmReset = true
                }
                .disabled(!ShortcutRegistry.commands.contains { store.isCustomized($0.id) })
            }

            let visible = ShortcutSearch.results(for: query, filter: filter, store: store)
            if visible.isEmpty {
                let hasNoCustomizations = filter == .customized && !hasQuery
                ContentUnavailableView(
                    localized(hasNoCustomizations ? "No Customized Shortcuts" : "No Matching Shortcuts"),
                    systemImage: hasNoCustomizations ? "keyboard" : "magnifyingglass"
                )
                .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(ShortcutDescriptor.Group.allCases, id: \.self) { group in
                        let commands = visible.filter { $0.group == group }
                        if !commands.isEmpty {
                            sectionHeading(group)
                            sectionRows(commands, group: group)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .border(.quaternary)
            }
        }
        .frame(height: 540)
        .background {
            if recording.id != nil {
                ShortcutKeyCapture(
                    handle: { event in recording.handle(event, store: store) },
                    cancel: { recording.cancel() }
                )
            }
        }
        .onChange(of: query) { recording.cancel() }
        .onChange(of: filter) { recording.cancel() }
        .onChange(of: tabsExpanded) { recording.cancel() }
        .onChange(of: appearanceExpanded) { recording.cancel() }
        .onDisappear { recording.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: ShortcutStore.didReset, object: store)) { _ in
            recording.cancel()
        }
        .alert(localized("Restore all default shortcuts?"), isPresented: $confirmReset) {
            Button(localized("Cancel"), role: .cancel) {}
            Button(localized("Restore All Defaults"), role: .destructive) { store.resetAll() }
        }
    }

    private func sectionHeading(_ group: ShortcutDescriptor.Group) -> some View {
        Text(localized(group.rawValue))
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(minHeight: 22)
            .listRowInsets(rowInsets)
            .listRowBackground(Color(nsColor: .textBackgroundColor))
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func sectionRows(_ commands: [ShortcutDescriptor], group: ShortcutDescriptor.Group) -> some View {
        let browsingAll = filter == .all && !hasQuery
        if browsingAll && group == .file {
            disclosureRows(commands, title: "Select Tab", isExpanded: $tabsExpanded) { $0.id.hasPrefix("tab.") }
        } else if browsingAll && group == .view {
            disclosureRows(commands, title: "Appearance and Layout", isExpanded: $appearanceExpanded) {
                $0.id.hasPrefix("appearance.") || $0.id.hasPrefix("width.")
            }
        } else {
            ForEach(commands) { row($0) }
        }
    }

    private func disclosureRows(_ commands: [ShortcutDescriptor], title: String, isExpanded: Binding<Bool>,
                                includes: (ShortcutDescriptor) -> Bool) -> some View {
        let nested = commands.filter(includes)
        let customized = nested.count { store.isCustomized($0.id) }
        return Group {
            ForEach(commands.filter { !includes($0) }) { row($0) }
            Button {
                isExpanded.wrappedValue.toggle()
            } label: {
                HStack(spacing: 10) {
                    Text(localized(title))
                    Spacer(minLength: 12)
                    if !isExpanded.wrappedValue && customized > 0 {
                        Text(String.localizedStringWithFormat(localized("%lld customized"), Int64(customized)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(localized(isExpanded.wrappedValue ? "Expanded" : "Collapsed"))
            .listRowInsets(rowInsets)
            if isExpanded.wrappedValue {
                ForEach(nested) { row($0, indented: true) }
            }
        }
    }

    private func row(_ descriptor: ShortcutDescriptor, indented: Bool = false) -> some View {
        let id = descriptor.id
        let title = localized(descriptor.titleKey)
        let selected = recording.id == id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(scope(of: descriptor))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button {
                    if selected { recording.cancel() } else { recording.start(id) }
                } label: {
                    if selected && recording.pending == nil {
                        Text(localized("Press keys…"))
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        keycaps(for: descriptor)
                    }
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityLabel(title + ", " + accessibleBindings(for: descriptor))
                .accessibilityHint(localized("Record shortcut"))

                Menu {
                    Button(localized("Clear Binding")) { recording.apply(.unbound, to: id, store: store) }
                        .disabled(store.bindings(for: descriptor).isEmpty)
                    Button(localized("Restore Default")) { recording.apply(.restoreDefault, to: id, store: store) }
                        .disabled(!store.isCustomized(id))
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel(localized("Shortcut Actions"))
            }
            .frame(minHeight: 30)
            if selected {
                if let error = recording.validation.map(message) {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Color.red)
                        .font(.callout)
                }
                HStack {
                    if recording.pending != nil {
                        Button(localized("Replace Binding")) { recording.replace(store: store) }
                        Text(localized("Press Return to replace or Esc to cancel"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(localized("Press Esc to cancel"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button(localized("Cancel")) { recording.cancel() }
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.leading, indented ? 14 : 0)
        .listRowInsets(rowInsets)
    }

    private func keycaps(for descriptor: ShortcutDescriptor) -> some View {
        let bindings = store.bindings(for: descriptor)
        return HStack(spacing: 6) {
            if bindings.isEmpty {
                Text(localized("Unassigned"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(bindings, id: \.self) { binding in
                    let shape = RoundedRectangle(cornerRadius: 5)
                    let glyphs = binding.keycapGlyphs
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        ForEach(glyphs.indices.dropLast(), id: \.self) { index in
                            Text(glyphs[index])
                                .font(.system(.callout, design: .monospaced, weight: .medium))
                        }
                        Text(glyphs.last ?? "")
                            .font(.system(.callout, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(minWidth: 28)
                    .background(shape.fill(Color(nsColor: .labelColor).opacity(0.06)))
                    .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleBindings(for: descriptor))
    }

    private func accessibleBindings(for descriptor: ShortcutDescriptor) -> String {
        let bindings = store.bindings(for: descriptor)
        return bindings.isEmpty ? localized("Unassigned") : bindings.map(\.display).joined(separator: ", ")
    }

    private func scope(of descriptor: ShortcutDescriptor) -> String {
        switch descriptor.group {
        case .format: localized("Rich Text")
        case .file where descriptor.id == "settings": localized("Application")
        case .view where descriptor.id.hasPrefix("appearance.") || descriptor.id.hasPrefix("width."):
            localized("Application")
        default: localized("Document Window")
        }
    }

    private func message(_ validation: ShortcutStore.Validation) -> String {
        switch validation {
        case .allowed:
            return ""
        case .invalid:
            return localized("Use Command or Control with a key, or press a function key.")
        case .reserved(let owner):
            let title = ShortcutRegistry.byID[owner].map { localized($0.titleKey) } ?? owner
            return String(format: localized("Reserved for %@."), title)
        case .conflict(let conflicts):
            let names = conflicts.compactMap { ShortcutRegistry.byID[$0].map { localized($0.titleKey) } }
            let owners = ListFormatter.localizedString(byJoining: names)
            if case .binding(let binding) = recording.pending {
                return String(format: localized("%@ is already assigned to %@."), binding.display, owners)
            }
            return String(format: localized("Already assigned to %@."), owners)
        }
    }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, comment: "Shortcut settings")
    }
}

@MainActor
struct ShortcutRecording {
    private(set) var id: String?
    private(set) var validation: ShortcutStore.Validation?
    private(set) var pending: ShortcutStore.Change?

    var conflicts: [String] {
        if case .conflict(let owners) = validation { return owners }
        return []
    }

    mutating func start(_ id: String) {
        cancel()
        self.id = id
    }

    mutating func cancel() {
        self = ShortcutRecording()
    }

    mutating func handle(_ event: NSEvent, store: ShortcutStore) -> Bool {
        guard let id else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53 && modifiers.isEmpty {
            cancel()
            return true
        }
        if pending != nil {
            // Preserve Tab navigation while keeping text out of the search field.
            if event.keyCode == 48 && modifiers.subtracting(.shift).isEmpty { return false }
            if !event.isARepeat && modifiers.isEmpty && [36, 76].contains(event.keyCode) {
                replace(store: store)
            }
            return true
        }
        if !event.isARepeat {
            apply(.binding(ShortcutBinding(event: event)), to: id, store: store)
        }
        return true
    }

    mutating func replace(store: ShortcutStore) {
        guard let id, let pending else { return }
        apply(pending, to: id, store: store, replacing: conflicts)
    }

    mutating func apply(_ change: ShortcutStore.Change, to id: String, store: ShortcutStore, replacing owners: [String] = []) {
        start(id)
        let result = store.apply(change, to: id, replacing: owners)
        switch result {
        case .allowed:
            cancel()
        case .conflict:
            pending = change
            validation = result
        default:
            validation = result
        }
    }
}

private struct ShortcutKeyCapture: NSViewRepresentable {
    let handle: (NSEvent) -> Bool
    let cancel: () -> Void

    func makeNSView(context: Context) -> CaptureView { CaptureView() }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.handle = handle
        view.cancel = cancel
    }

    static func dismantleNSView(_ view: CaptureView, coordinator: Void) { view.stop() }

    final class CaptureView: NSView {
        var handle: ((NSEvent) -> Bool)?
        var cancel: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose),
                                                   name: NSWindow.willCloseNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, window.isKeyWindow, event.window === window,
                      let handle = self.handle else { return event }
                return handle(event) ? nil : event
            }
        }

        @objc private func windowWillClose() {
            stop()
            cancel?()
        }

        func stop() {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
