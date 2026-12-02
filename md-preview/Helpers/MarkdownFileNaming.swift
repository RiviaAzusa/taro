import Foundation

nonisolated enum MarkdownFileNaming {
    static var newFileBaseName: String {
        NSLocalizedString("Untitled", comment: "Base name for new Markdown files")
    }

    static func createUniqueFile(in folder: URL, base: String, contents: Data) throws -> URL {
        for index in 0..<1000 {
            let name = index == 0 ? base : "\(base)(\(index))"
            let url = folder.appendingPathComponent(name).appendingPathExtension("md")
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
