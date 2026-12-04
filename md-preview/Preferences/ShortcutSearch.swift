import Foundation

enum ShortcutSearch {
    enum Filter: String, CaseIterable {
        case all = "All"
        case customized = "Customized"
    }

    private static let chinese = Bundle.main.path(forResource: "zh-Hans", ofType: "lproj").flatMap(Bundle.init(path:))

    @MainActor
    static func results(for query: String, binding: ShortcutBinding? = nil,
                        filter: Filter, store: ShortcutStore) -> [ShortcutDescriptor] {
        ShortcutRegistry.commands.filter { descriptor in
            guard filter == .all || store.isCustomized(descriptor.id) else { return false }
            let bindings = store.bindings(for: descriptor)
            if let binding, !bindings.contains(binding) { return false }
            return matches(query, descriptor: descriptor, bindings: bindings)
        }
    }

    static func matches(_ query: String, descriptor: ShortcutDescriptor, bindings: [ShortcutBinding]) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let keys = [descriptor.titleKey, descriptor.group.rawValue]
        let names = keys.flatMap { key in
            [key, NSLocalizedString(key, comment: "Shortcut search"), chinese?.localizedString(forKey: key, value: nil, table: nil) ?? key]
        }
        let fields = names + [descriptor.keywords] + bindings.map { canonicalChord($0.display) }
        return terms.allSatisfy { term in
            let needle = canonicalChord(String(term))
            return fields.contains { $0.localizedStandardContains(needle) }
        }
    }

    private static func canonicalChord(_ text: String) -> String {
        let modifiers = text.prefix { "⌃⌥⇧⌘".contains($0) }
        return String(modifiers.sorted()) + text.dropFirst(modifiers.count)
    }
}
