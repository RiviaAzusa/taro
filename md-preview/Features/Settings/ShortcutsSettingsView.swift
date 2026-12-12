import AppKit
import SwiftUI

struct ShortcutsSettingsView: View {
    @ObservedObject var store: ShortcutStore = .shared
    @State private var filter: ShortcutSearch.Filter = .all
    @State private var tabsExpanded = false
    @State private var appearanceExpanded = false
    @State private var capture = ShortcutSettingsCapture()
    @State private var confirmReset = false

    private let rowInsets = EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
    private var hasQuery: Bool { capture.binding != nil || capture.query.contains { !$0.isWhitespace } }

    var body: some View {
        VStack(spacing: 10) {
            searchControls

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
                    capture.cancel()
                    confirmReset = true
                }
                .disabled(!ShortcutRegistry.commands.contains { store.isCustomized($0.id) })
            }

            let visible = ShortcutSearch.results(for: capture.query, binding: capture.binding, filter: filter, store: store)
            if visible.isEmpty {
                emptyState.frame(maxHeight: .infinity)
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
            if capture.id != nil || capture.isCapturingFilter {
                ShortcutKeyCapture(
                    handle: { event in capture.handle(event, store: store) },
                    cancel: { capture.cancel() }
                )
            }
        }
        .onChange(of: filter) { capture.cancel() }
        .onChange(of: tabsExpanded) { capture.cancel() }
        .onChange(of: appearanceExpanded) { capture.cancel() }
        .onDisappear { capture.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: ShortcutStore.didReset, object: store)) { _ in
            capture.cancel()
        }
        .alert(localized("Restore all default shortcuts?"), isPresented: $confirmReset) {
            Button(localized("Cancel"), role: .cancel) {}
            Button(localized("Restore All Defaults"), role: .destructive) { store.resetAll() }
        }
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(text: Binding(get: { capture.query }, set: { capture.setQuery($0) }),
                          prompt: Text(localized("Search shortcuts"))) {
                    Text(localized("Search shortcuts"))
                }
                .textFieldStyle(.roundedBorder)

                if let binding = capture.binding {
                    Button {
                        capture.clearFilter()
                    } label: {
                        HStack(spacing: 5) {
                            Text(binding.display)
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel(localized("Clear Key Filter"))
                    .accessibilityValue(binding.display)
                    .help(localized("Clear Key Filter"))
                }

                Toggle(isOn: Binding(get: { capture.isCapturingFilter }, set: { enabled in
                    if enabled { capture.startFilter() } else { capture.cancel() }
                })) {
                    Label(localized("Filter by Keys"), systemImage: "keyboard")
                }
                .toggleStyle(.button)
                .labelStyle(.titleAndIcon)
                .accessibilityHint(localized("Press a key combination to filter. Esc cancels."))
            }

            if capture.isCapturingFilter {
                Text(localized("Press a key combination to filter. Esc cancels."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let binding = capture.binding {
            let title = filter == .customized ? "No Customized Commands Use %@" : "No Commands Use %@"
            ContentUnavailableView(String(format: localized(title), binding.display), systemImage: "keyboard")
        } else if filter == .customized && !hasQuery {
            ContentUnavailableView(localized("No Customized Shortcuts"), systemImage: "keyboard")
        } else {
            ContentUnavailableView(localized("No Matching Shortcuts"), systemImage: "magnifyingglass")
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
        let selected = capture.id == id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(scope(of: descriptor))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if descriptor.category != .customizable {
                    Text(accessibleBindings(for: descriptor))
                        .font(.system(.callout, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 250, alignment: .trailing)
                } else {
                    Button {
                        if selected { capture.cancel() } else { capture.startRecording(id) }
                    } label: {
                        if selected && capture.pending == nil {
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
                        Button(localized("Clear Binding")) { capture.apply(.unbound, to: id, store: store) }
                            .disabled(store.bindings(for: descriptor).isEmpty)
                        Button(localized("Restore Default")) { capture.apply(.restoreDefault, to: id, store: store) }
                            .disabled(!store.isCustomized(id))
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel(localized("Shortcut Actions"))
                }
            }
            .frame(minHeight: 30)
            if selected {
                if let error = capture.validation.map(message) {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Color.red)
                        .font(.callout)
                }
                HStack(alignment: .firstTextBaseline) {
                    if capture.pending != nil {
                        Button(localized("Replace Binding")) { capture.replace(store: store) }
                        Text(localized("Press Return to replace or Esc to cancel"))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(localized("Press Esc to cancel"))
                            .foregroundStyle(.secondary)
                    }
                    Button(localized("Cancel")) { capture.cancel() }
                }
                .font(.caption)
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
        if descriptor.category != .customizable {
            return localized(descriptor.group.rawValue) + " · " + NSLocalizedString("Not customizable", comment: "Fixed shortcut")
        }
        if ["previousHeading", "nextHeading"].contains(descriptor.id), !store.isCustomized(descriptor.id) {
            return NSLocalizedString("Read-Only", comment: "Heading shortcut scope")
        }
        return switch descriptor.group {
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
            if case .binding(let binding) = capture.pending {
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
struct ShortcutSettingsCapture {
    private(set) var query = ""
    private(set) var binding: ShortcutBinding?
    private(set) var isCapturingFilter = false
    private(set) var id: String?
    private(set) var validation: ShortcutStore.Validation?
    private(set) var pending: ShortcutStore.Change?

    var conflicts: [String] {
        if case .conflict(let owners) = validation { return owners }
        return []
    }

    mutating func setQuery(_ newValue: String) {
        guard query != newValue else { return }
        clearFilter()
        query = newValue
    }

    mutating func startFilter() {
        cancel()
        isCapturingFilter = true
    }

    mutating func clearFilter() {
        cancel()
        binding = nil
    }

    mutating func startRecording(_ id: String) {
        cancel()
        self.id = id
    }

    mutating func cancel() {
        isCapturingFilter = false
        id = nil
        validation = nil
        pending = nil
    }

    mutating func handle(_ event: NSEvent, store: ShortcutStore) -> Bool {
        guard id != nil || isCapturingFilter else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53 && modifiers.isEmpty {
            cancel()
            return true
        }
        // Preserve Tab navigation while keeping text out of the search field.
        if isCapturingFilter || pending != nil,
           event.keyCode == 48 && modifiers.subtracting(.shift).isEmpty { return false }
        if isCapturingFilter {
            if !event.isARepeat {
                let candidate = ShortcutBinding(event: event)
                if candidate.isValid || ShortcutRegistry.contextual.contains(where: { $0.defaults.contains(candidate) }) {
                    binding = candidate
                    query = ""
                    cancel()
                }
            }
            return true
        }
        guard let id else { return false }
        if pending != nil {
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
        startRecording(id)
        let result = store.apply(change, to: id, replacing: owners)
        switch result {
        case .allowed:
            if let binding, let descriptor = ShortcutRegistry.byID[id], !store.bindings(for: descriptor).contains(binding) {
                self.binding = nil
            }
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
