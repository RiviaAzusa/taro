import Darwin
import Foundation

nonisolated enum AttachmentStoragePolicy {
    case documentSubfolder(String)

    static let pastedImages = Self.documentSubfolder("assets")

    func directory(for document: URL) -> URL {
        switch self {
        case .documentSubfolder(let name):
            return document.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        }
    }

    func save(_ images: [PastedImage], for document: URL, date: Date = .now) throws -> [URL] {
        let folder = directory(for: document)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var saved: [URL] = []
        do {
            for image in images {
                saved.append(try Self.write(image, in: folder, date: date))
            }
            return saved
        } catch {
            Self.remove(saved)
            throw error
        }
    }

    static func remove(_ images: [URL]) {
        for image in images {
            try? FileManager.default.removeItem(at: image)
        }
    }

    private static func write(_ image: PastedImage, in folder: URL, date: Date) throws -> URL {
        let stem = fileStem(originalName: image.originalName, date: date)
        let staged = folder.appendingPathComponent(".taro-\(UUID().uuidString)")
        try image.data.write(to: staged, options: .atomic)
        defer { try? FileManager.default.removeItem(at: staged) }

        // Publish the complete file without overwriting an existing entry,
        // even when another window or process pastes into the same folder.
        var suffix = 0
        while true {
            let name = suffix == 0 ? stem : "\(stem)-\(suffix)"
            let destination = folder.appendingPathComponent("\(name).\(image.fileExtension)")
            if renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                return destination
            }
            let code = errno
            guard code == EEXIST else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                              userInfo: [NSFilePathErrorKey: destination.path])
            }
            suffix += 1
        }
    }

    private static func fileStem(originalName: String?, date: Date) -> String {
        if let originalName {
            let unsafe = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
            let cleaned = originalName.components(separatedBy: unsafe).joined()
            let stem = (cleaned as NSString).deletingPathExtension
            let candidate = stem
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            if !candidate.isEmpty, !["image", "paste", "screenshot"].contains(candidate.lowercased()) {
                // Leave room within NAME_MAX for the extension and a collision suffix.
                var bytes = 0
                let bounded = stem.prefix { character in
                    bytes += String(character).utf8.count
                    return bytes <= 220
                }
                if !bounded.isEmpty { return String(bounded) }
            }
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMddHHmmss"
        return "image-\(formatter.string(from: date))"
    }
}
