import Foundation

struct ProjectNavigatorContextMenuTarget: Equatable {
    let url: URL
    let isDirectory: Bool
    let row: Int

    var creationFolderURL: URL {
        isDirectory ? url : url.deletingLastPathComponent()
    }

    var renameRow: Int? {
        row >= 0 ? row : nil
    }
}

struct ProjectNavigatorRename {
    let url: URL
    let openOnCommit: Bool

    static func normalizedName(_ typed: String, for url: URL) -> String {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = WorkspaceItemKind(url: url, isDirectory: url.hasDirectoryPath)
        guard kind == .document, !name.isEmpty, name != ".", name != "..",
              (name as NSString).pathExtension.isEmpty else { return name }
        return name + ".md"
    }

    func finish(at finalURL: URL, committed: Bool, reveal: (URL) -> Void, onSelectFile: ((URL) -> Void)?) {
        if committed && openOnCommit && !finalURL.hasDirectoryPath {
            onSelectFile?(finalURL)
        } else {
            reveal(finalURL)
        }
    }
}

enum ProjectNavigatorKeyAction {
    case rename
    case activate
    case quickLook
    case moveToTrash
}

enum ProjectNavigatorActivationTrigger {
    case click(modifiers: ProjectNavigatorInteractionPolicy.Modifiers)
    case doubleClick
    case keyboard(quickLook: Bool)
}

enum ProjectNavigatorActivationAction: Equatable {
    case select
    case preview
    case openDocument(newTab: Bool)
    case openWithDefaultApplication
    case quickLook
    case toggleDirectory
    case none
}

enum ProjectNavigatorInteractionPolicy {
    struct Modifiers: OptionSet, Hashable {
        let rawValue: Int

        static let command = Modifiers(rawValue: 1 << 0)
        static let option = Modifiers(rawValue: 1 << 1)
        static let control = Modifiers(rawValue: 1 << 2)
        static let shift = Modifiers(rawValue: 1 << 3)
    }

    static func keyboardAction(
        characters: String,
        modifiers: Modifiers,
        isEditing: Bool
    ) -> ProjectNavigatorKeyAction? {
        guard !isEditing else { return nil }
        if modifiers.isEmpty {
            switch characters {
            case "\r", "\u{3}": return .rename
            case " ": return .quickLook
            default: return nil
            }
        }
        guard modifiers == .command else { return nil }
        switch characters {
        case "o", "O", "\u{F701}": return .activate
        case "\u{7f}", "\u{8}": return .moveToTrash
        default: return nil
        }
    }

    static func activationAction(
        for kind: WorkspaceItemKind,
        trigger: ProjectNavigatorActivationTrigger
    ) -> ProjectNavigatorActivationAction {
        if kind == .directory {
            switch trigger {
            case .click, .keyboard: return .toggleDirectory
            case .doubleClick: return .none
            }
        }
        switch (kind, trigger) {
        case (.document, .click(let modifiers)):
            return .openDocument(newTab: modifiers == .command)
        case (.document, .keyboard):
            return .openDocument(newTab: false)
        case (.document, .doubleClick):
            return .none
        case (.external, .click(let modifiers)):
            return modifiers.isEmpty ? .preview : .select
        case (.external, .doubleClick), (.external, .keyboard(quickLook: false)):
            return .openWithDefaultApplication
        case (.external, .keyboard(quickLook: true)):
            return .quickLook
        default:
            return .none
        }
    }

    static func canShowContextMenu(row: Int, isPlaceholder: Bool) -> Bool {
        row >= 0 && !isPlaceholder
    }
}
