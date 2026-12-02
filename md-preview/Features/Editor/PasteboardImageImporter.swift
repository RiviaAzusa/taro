import AppKit
import ImageIO
import UniformTypeIdentifiers

nonisolated struct PastedImage {
    let data: Data
    let fileExtension: String
    let originalName: String?

    init(data: Data, type: UTType?, originalName: String?) throws {
        self.originalName = originalName
        if let type, let fileExtension = Self.webExtension(for: type, originalName: originalName) {
            guard !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            self.data = data
            self.fileExtension = fileExtension
            return
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let type = UTType(identifier as String),
           let fileExtension = Self.webExtension(for: type, originalName: originalName) {
            self.data = data
            self.fileExtension = fileExtension
            return
        }

        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let png = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
        self.data = png as Data
        self.fileExtension = "png"
    }

    private static let webExtensions = [
        "png", "apng", "jpeg", "jpg", "jpe", "gif", "webp", "svg", "avif", "bmp", "ico",
    ]

    static func webExtension(for type: UTType, originalName: String? = nil) -> String? {
        if let originalName {
            let ext = (originalName as NSString).pathExtension
            if webExtensions.contains(ext.lowercased()), UTType(filenameExtension: ext) == type {
                return ext
            }
        }
        if type == .jpeg { return "jpg" }
        return webExtensions.first { UTType(filenameExtension: $0) == type }
    }
}

@MainActor
enum PasteboardImageImporter {
    enum Item {
        case file(URL)
        case data(Data, UTType, name: String?)

        func image() throws -> PastedImage {
            switch self {
            case .file(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try PastedImage(data: Data(contentsOf: url),
                                       type: UTType(filenameExtension: url.pathExtension),
                                       originalName: url.lastPathComponent)
            case .data(let data, let type, let name):
                return try PastedImage(data: data, type: type, originalName: name)
            }
        }
    }

    private static let archiveType = NSPasteboard.PasteboardType(UTType.webArchive.identifier)

    static func items(from pasteboard: NSPasteboard) -> [Item]? {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
        if items.allSatisfy({ $0.types.contains(.fileURL) }) {
            guard let files = pasteboard.readObjects(forClasses: [NSURL.self],
                                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
                  files.count == items.count,
                  files.allSatisfy({ !$0.hasDirectoryPath && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true })
            else { return nil }
            return files.map(Item.file)
        }

        // A Finder selection containing any non-image file belongs to the default paste path.
        guard items.count == 1, let item = items.first, !item.types.contains(.fileURL) else { return nil }
        let archive = item.data(forType: archiveType).flatMap { try? WebArchive($0) }
        let html = item.string(forType: .html) ?? archive?.html
        let img = html.flatMap(singleImageSource(in:))
        if html != nil && img == nil { return nil }
        if html == nil && item.types.contains(archiveType) && archive?.containsImage != true { return nil }
        if img == nil && archive?.containsImage != true && item.types.contains(.rtf) { return nil }

        let url = img.flatMap(URL.init(string:))
        let clipboardURL = item.string(forType: .URL)
        if let plain = item.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plain.isEmpty, plain != img,
           !(plain == clipboardURL && (img != nil || archive?.containsImage == true)) {
            return nil
        }
        let urlName = NSPasteboard.PasteboardType("public.url-name")
        let name = [url?.lastPathComponent, item.string(forType: urlName),
                    clipboardURL.flatMap(URL.init(string:))?.lastPathComponent]
            .compactMap { $0 }
            .first { UTType(filenameExtension: ($0 as NSString).pathExtension)?.conforms(to: .image) == true }

        if let img, let item = embeddedImage(img, name: name) { return [item] }
        if let image = archive?.image(matching: img, name: name) { return [image] }
        if item.types.contains(.rtfd) {
            if let attachment = item.data(forType: .rtfd).flatMap(singleImageAttachment(in:)) {
                return [attachment]
            }
            if img == nil { return nil }
        }
        let types = item.types.compactMap { flavor -> (NSPasteboard.PasteboardType, UTType)? in
            guard let type = UTType(flavor.rawValue), type.conforms(to: .image) else { return nil }
            return (flavor, type)
        }
        // Pasteboards can offer a Web image alongside a TIFF compatibility representation.
        for (flavor, type) in types where PastedImage.webExtension(for: type) != nil {
            if let data = item.data(forType: flavor), !data.isEmpty { return [.data(data, type, name: name)] }
        }
        for (flavor, type) in types {
            if let data = item.data(forType: flavor), !data.isEmpty { return [.data(data, type, name: name)] }
        }
        return nil
    }

    private static func singleImageAttachment(in data: Data) -> Item? {
        guard let text = NSAttributedString(rtfd: data, documentAttributes: nil), text.length == 1,
              let attachment = text.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
              let file = attachment.fileWrapper, file.isRegularFile,
              let contents = file.regularFileContents, !contents.isEmpty,
              let name = file.preferredFilename ?? file.filename,
              let type = UTType(filenameExtension: (name as NSString).pathExtension),
              type.conforms(to: .image) else { return nil }
        return .data(contents, type, name: name)
    }

    private static func singleImageSource(in html: String) -> String? {
        // Match quoted attributes as units. Text and any tags outside these
        // wrappers (including table markup) leave a nonempty remainder.
        let tags = #"<(?:/?(?:html|head|body|div|span|p|a|meta|img)|!doctype)(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>"#
        let fragment = html.replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: "", options: .regularExpression)
        let pattern = try! NSRegularExpression(pattern: tags, options: .caseInsensitive)
        let matches = pattern.matches(in: fragment, range: NSRange(fragment.startIndex..., in: fragment))
        let images = matches.compactMap { Range($0.range, in: fragment).map { fragment[$0] } }
            .filter { $0.lowercased().hasPrefix("<img") }
        guard images.count == 1, let image = images.first,
              fragment.replacingOccurrences(of: tags, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let attributes = try! NSRegularExpression(
            pattern: #"([^\s=<>/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?"#)
        let tag = String(image.dropFirst(4).dropLast())
        for match in attributes.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let key = Range(match.range(at: 1), in: tag), tag[key].lowercased() == "src" else { continue }
            for index in 2...4 {
                if let value = Range(match.range(at: index), in: tag) {
                    return String(tag[value]).replacingOccurrences(of: "&amp;", with: "&")
                }
            }
        }
        return nil
    }

    private static func embeddedImage(_ source: String, name: String?) -> Item? {
        guard source.hasPrefix("data:"),
              let comma = source.firstIndex(of: ",") else { return nil }
        let metadata = source[source.index(source.startIndex, offsetBy: 5)..<comma].split(separator: ";")
        guard let mime = metadata.first, let type = UTType(mimeType: String(mime)),
              type.conforms(to: .image) else { return nil }
        let payload = String(source[source.index(after: comma)...])
        if metadata.last == "base64" {
            guard let data = Data(base64Encoded: payload.removingPercentEncoding ?? payload), !data.isEmpty else { return nil }
            return .data(data, type, name: name)
        }
        guard let text = payload.removingPercentEncoding, !text.isEmpty else { return nil }
        return .data(Data(text.utf8), type, name: name)
    }

    private struct WebArchive {
        let main: [String: Any]
        let resources: [[String: Any]]

        init(_ data: Data) throws {
            guard let archive = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let main = archive["WebMainResource"] as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.main = main
            resources = archive["WebSubresources"] as? [[String: Any]] ?? []
        }

        var html: String? {
            guard main["WebResourceMIMEType"] as? String == "text/html",
                  let data = main["WebResourceData"] as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }

        var containsImage: Bool {
            guard let mime = main["WebResourceMIMEType"] as? String else { return false }
            return UTType(mimeType: mime)?.conforms(to: .image) == true
        }

        func image(matching src: String?, name: String?) -> Item? {
            let base = (main["WebResourceURL"] as? String).flatMap(URL.init(string:))
            let resolved = src.flatMap { URL(string: $0, relativeTo: base)?.absoluteString }
            let resource = src == nil ? main : resources.first {
                let url = $0["WebResourceURL"] as? String
                return url == resolved || url == src
            }
            guard let resource, let data = resource["WebResourceData"] as? Data, !data.isEmpty,
                  let mime = resource["WebResourceMIMEType"] as? String,
                  let type = UTType(mimeType: mime), type.conforms(to: .image) else { return nil }
            let url = (resource["WebResourceURL"] as? String).flatMap(URL.init(string:))
            return .data(data, type, name: name ?? url?.lastPathComponent)
        }
    }
}
