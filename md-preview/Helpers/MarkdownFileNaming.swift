import Foundation

nonisolated enum MarkdownFileNaming {
    static var newFileBaseName: String {
        NSLocalizedString("Untitled", comment: "Base name for new Markdown files")
    }

    static func candidateFileNames(base: String, preferring preferred: String? = nil) -> [String] {
        var names = (0..<1000).map { index in
            index == 0 ? "\(base).md" : "\(base)(\(index)).md"
        }
        if let preferred, let index = names.firstIndex(of: preferred) {
            names.remove(at: index)
            names.insert(preferred, at: 0)
        }
        return names
    }

    static func availableFileName(in folder: URL, base: String, reserved: Set<String> = []) -> String {
        let names = candidateFileNames(base: base)
        // Keep displaying a name if all candidates are taken. The write
        // still reports exhaustion if none has become available by then.
        return names.first { name in
            !reserved.contains(name)
                && !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
        } ?? names[names.count - 1]
    }

    static func createUniqueFile(in folder: URL, base: String, contents: Data,
                                 preferring preferred: String? = nil,
                                 excluding reserved: Set<String> = []) throws -> URL {
        for name in candidateFileNames(base: base, preferring: preferred) where !reserved.contains(name) {
            let url = folder.appendingPathComponent(name)
            do {
                try contents.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists, userInfo: [NSURLErrorKey: folder])
    }
}
