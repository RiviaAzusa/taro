import AppKit
import Combine

@MainActor
final class ShortcutStore: NSObject, ObservableObject {
    enum Change: Codable, Equatable {
        case binding(ShortcutBinding)
        case unbound
        case restoreDefault
    }

    enum Validation: Equatable {
        case allowed
        case invalid
        case reserved(String)
        case conflict([String])
    }

    static let shared = ShortcutStore()
    static let didChange = Notification.Name("ShortcutStoreDidChange")

    private static let defaultsKey = "MarkdownPreview.shortcuts"
    private let defaults: UserDefaults
    @Published private var overrides: [String: Change]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let data = defaults.data(forKey: Self.defaultsKey)
        overrides = data.flatMap { try? JSONDecoder().decode([String: Change].self, from: $0) } ?? [:]
        super.init()
    }

    func isCustomized(_ id: String) -> Bool {
        overrides[id] != nil
    }

    func bindings(for descriptor: ShortcutDescriptor) -> [ShortcutBinding] {
        bindings(for: descriptor, change: overrides[descriptor.id] ?? .restoreDefault)
    }

    private func bindings(for descriptor: ShortcutDescriptor, change: Change) -> [ShortcutBinding] {
        switch change {
        case .binding(let binding): [binding]
        case .unbound: []
        case .restoreDefault: descriptor.defaults
        }
    }

    func validate(_ change: Change, for id: String) -> Validation {
        guard let descriptor = ShortcutRegistry.byID[id], descriptor.category == .customizable else { return .invalid }
        let layout = ShortcutMenuKeys()
        let proposed = bindings(for: descriptor, change: change)
        let equivalents = Set(proposed.map(layout.equivalent))
        for binding in proposed {
            let key = layout.equivalent(binding)
            if let reserved = ShortcutRegistry.system.first(where: { $0.defaults.map(layout.equivalent).contains(key) }) {
                return .reserved(reserved.id)
            }
            guard binding.isValid else { return .invalid }
            if let reserved = ShortcutRegistry.contextual.first(where: { $0.defaults.map(layout.equivalent).contains(key) }) {
                return .reserved(reserved.id)
            }
        }
        let conflicts = ShortcutRegistry.commands.filter { other in
            other.id != id && bindings(for: other).map(layout.equivalent).contains(where: equivalents.contains)
        }
        return conflicts.isEmpty ? .allowed : .conflict(conflicts.map(\.id))
    }

    /// The expected owner prevents confirmation from replacing a different shortcut.
    @discardableResult
    func apply(_ change: Change, to id: String, replacing owners: [String] = []) -> Validation {
        let validation = validate(change, for: id)
        var updated = overrides
        switch validation {
        case .allowed:
            break
        case .conflict(let conflicts) where conflicts == owners:
            for conflict in conflicts { updated[conflict] = .unbound }
        default:
            return validation
        }
        if let descriptor = ShortcutRegistry.byID[id], bindings(for: descriptor, change: change) == descriptor.defaults {
            updated.removeValue(forKey: id)
        } else {
            updated[id] = change
        }
        persist(updated)
        return .allowed
    }

    func resetAll() {
        persist([:])
    }

    private func persist(_ updated: [String: Change]) {
        guard updated != overrides, let data = try? JSONEncoder().encode(updated) else { return }
        if updated.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(data, forKey: Self.defaultsKey)
        }
        overrides = updated
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

@MainActor
final class ShortcutMenuBindings: NSObject {
    private let store: ShortcutStore
    private var items: [String: [NSMenuItem]] = [:]
    private var layout = ShortcutMenuKeys()

    init(store: ShortcutStore) {
        self.store = store
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: ShortcutStore.didChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil)
    }

    func attach(_ item: NSMenuItem, to id: String) {
        guard let descriptor = ShortcutRegistry.byID[id], descriptor.category != .contextual else {
            assertionFailure("Unknown menu shortcut: \(id)")
            return
        }
        var equivalents = [item]
        for _ in descriptor.defaults.dropFirst() {
            let alias = NSMenuItem(title: item.title, action: item.action, keyEquivalent: "")
            alias.target = item.target
            alias.isHidden = true
            alias.allowsKeyEquivalentWhenHidden = true
            item.menu?.addItem(alias)
            equivalents.append(alias)
        }
        items[id] = equivalents
        update(equivalents, for: descriptor)
    }

    @objc private func refresh() {
        layout = ShortcutMenuKeys()
        for (id, equivalents) in items {
            if let descriptor = ShortcutRegistry.byID[id] {
                update(equivalents, for: descriptor)
            }
        }
    }

    private func update(_ items: [NSMenuItem], for descriptor: ShortcutDescriptor) {
        let bindings = store.bindings(for: descriptor)
        for (index, item) in items.enumerated() {
            let binding = bindings.indices.contains(index) ? layout.equivalent(bindings[index]) : nil
            item.keyEquivalent = binding?.key ?? ""
            item.keyEquivalentModifierMask = binding?.modifiers ?? []
        }
    }
}

/// AppKit matches the character produced by Shift (for example "&" for
/// Shift-7 on a US keyboard). Resolve it using the current input source.
@MainActor
struct ShortcutMenuKeys {
    struct Equivalent: Hashable {
        let key: String
        let modifiers: NSEvent.ModifierFlags

        func hash(into hasher: inout Hasher) {
            hasher.combine(key)
            hasher.combine(modifiers.rawValue)
        }
    }

    private var shifted: [String: String] = [:]

    init() {
        for code in UInt16(0)..<128 {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "",
                                               charactersIgnoringModifiers: "", isARepeat: false, keyCode: code),
                  let base = event.characters(byApplyingModifiers: .command), base.unicodeScalars.count == 1,
                  let key = event.characters(byApplyingModifiers: [.command, .shift]), key.unicodeScalars.count == 1,
                  key != base else { continue }
            shifted[base.lowercased()] = key
        }
    }

    func equivalent(_ binding: ShortcutBinding) -> Equivalent {
        if binding.modifiers.contains(.shift) {
            let key = shifted[binding.key] ?? binding.key.uppercased()
            if key != binding.key {
                return Equivalent(key: key, modifiers: binding.modifiers.subtracting(.shift))
            }
        }
        return Equivalent(key: binding.key, modifiers: binding.modifiers)
    }
}
