import Foundation
import UniformTypeIdentifiers

nonisolated struct FileTreeSettings: Codable, Hashable, Sendable {
    enum Mode: String, Codable, CaseIterable {
        case documents, attachments, all
    }

    enum Attachment: String, Codable, CaseIterable {
        case images, pdf, media, office

        init?(extension ext: String) {
            switch ext {
            case "doc", "docx", "docm", "xls", "xlsx", "xlsm", "ppt", "pptx", "pptm",
                 "pages", "numbers", "key":
                self = .office
            case "pdf": self = .pdf
            default:
                guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
                if type.conforms(to: .image) { self = .images }
                else if type.conforms(to: .audiovisualContent) { self = .media }
                else { return nil }
            }
        }
    }

    struct Rule: Codable, Hashable, Identifiable {
        var id = UUID()
        var pattern: String
        var enabled = true

        func matches(_ path: String) -> Bool {
            guard enabled, !pattern.isEmpty else { return false }
            let tokens = pattern.split(separator: "/")
            if tokens.count == 2, tokens[0] == "**", let name = path.split(separator: "/").last {
                return fnmatch(String(tokens[1]), String(name), FNM_CASEFOLD) == 0
            }
            let parts = path.split(separator: "/")
            var positions: Set<Int> = [0]
            for token in tokens {
                if token == "**" {
                    guard let start = positions.min() else { return false }
                    positions = Set(start...parts.count)
                } else {
                    let glob = String(token)
                    positions = Set(positions.compactMap { i in
                        guard i < parts.count, fnmatch(glob, String(parts[i]), FNM_CASEFOLD) == 0 else { return nil }
                        return i + 1
                    })
                }
                if positions.isEmpty { return false }
            }
            return positions.contains(parts.count)
        }
    }

    static let defaultRules = [Rule(pattern: "**/node_modules"), Rule(pattern: "**/__pycache__")]
    var mode = Mode.attachments
    var attachments = Set(Attachment.allCases)
    var rules = defaultRules

    func includes(_ url: URL, relativePath: String, isDirectory: Bool) -> Bool {
        if mode == .all { return true }
        if rules.contains(where: { $0.matches(relativePath) }) { return false }
        if isDirectory || WorkspaceItemKind(url: url, isDirectory: false) == .document { return true }
        guard mode == .attachments, let type = Attachment(extension: url.pathExtension.lowercased()) else {
            return false
        }
        return attachments.contains(type)
    }

    static let didChange = Notification.Name("FileTreeSettings.didChange")
    private static let key = "FileTree.displaySettings"

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }

    @MainActor func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
