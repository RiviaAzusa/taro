import Foundation
import Markdown

nonisolated extension MarkdownAssetResolution {
    /// Returns a URL-safe relative Markdown destination.
    static func markdownPath(for imageURL: URL, from markdownFile: URL) -> String? {
        guard let path = relativePath(from: markdownFile, to: imageURL), !path.isEmpty else {
            return nil
        }
        return encodedMarkdownPath(path)
    }

    fileprivate static func encodedMarkdownPath(_ path: String) -> String {
        // Markdown can interpret parentheses as delimiters and ampersands as
        // character references, even though both are valid URL path characters.
        let allowedCharacters = CharacterSet.urlPathAllowed
            .subtracting(CharacterSet(charactersIn: "()&"))
        return path
            .split(separator: "/", omittingEmptySubsequences: false)
            .map {
                String($0).addingPercentEncoding(withAllowedCharacters: allowedCharacters)
                    ?? String($0)
            }
            .joined(separator: "/")
    }

    /// Rewrites inline image destinations while leaving alt text and titles
    /// untouched. This is intentionally scoped to image syntax, not arbitrary
    /// prose or code containing the same path.
    static func replacingImagePath(in markdown: String,
                                   from oldPath: String,
                                   to newPath: String) -> String? {
        var collector = MarkdownImageRangeCollector(source: markdown, matching: oldPath)
        collector.visit(Document(parsing: markdown))
        guard !collector.ranges.isEmpty else { return nil }

        let nsMarkdown = markdown as NSString
        let destinationRanges = collector.ranges.compactMap {
            imageDestinationRange(in: markdown, imageRange: $0)
        }.sorted { $0.location < $1.location }
        guard !destinationRanges.isEmpty else { return nil }

        var result = ""
        result.reserveCapacity(markdown.count)
        var cursor = 0
        for pathRange in destinationRanges {
            result += nsMarkdown.substring(with: NSRange(
                location: cursor,
                length: pathRange.location - cursor
            ))
            result += newPath
            cursor = pathRange.location + pathRange.length
        }
        result += nsMarkdown.substring(from: cursor)
        return result
    }

    private static func imageDestinationRange(in markdown: String,
                                              imageRange: NSRange) -> NSRange? {
        guard let range = Range(imageRange, in: markdown) else { return nil }
        var index = range.lowerBound
        guard index < range.upperBound, markdown[index] == "!" else { return nil }
        index = markdown.index(after: index)
        guard index < range.upperBound, markdown[index] == "[" else { return nil }
        index = markdown.index(after: index)

        var labelDepth = 1
        while index < range.upperBound, labelDepth > 0 {
            switch markdown[index] {
            case "\\":
                index = markdown.index(after: index)
                if index < range.upperBound {
                    index = markdown.index(after: index)
                }
            case "[":
                labelDepth += 1
                index = markdown.index(after: index)
            case "]":
                labelDepth -= 1
                index = markdown.index(after: index)
            default:
                index = markdown.index(after: index)
            }
        }
        guard labelDepth == 0,
              index < range.upperBound,
              markdown[index] == "(" else { return nil }
        index = markdown.index(after: index)
        while index < range.upperBound, markdown[index].isWhitespace {
            index = markdown.index(after: index)
        }
        guard index < range.upperBound else { return nil }

        if markdown[index] == "<" {
            let destinationStart = markdown.index(after: index)
            index = destinationStart
            while index < range.upperBound {
                if markdown[index] == "\\" {
                    index = markdown.index(after: index)
                    if index < range.upperBound {
                        index = markdown.index(after: index)
                    }
                } else if markdown[index] == ">" {
                    return NSRange(destinationStart..<index, in: markdown)
                } else if markdown[index].isNewline {
                    return nil
                } else {
                    index = markdown.index(after: index)
                }
            }
            return nil
        }

        let destinationStart = index
        var parenthesisDepth = 0
        while index < range.upperBound {
            switch markdown[index] {
            case "\\":
                index = markdown.index(after: index)
                if index < range.upperBound {
                    index = markdown.index(after: index)
                }
            case "(":
                parenthesisDepth += 1
                index = markdown.index(after: index)
            case ")":
                guard parenthesisDepth > 0 else {
                    return NSRange(destinationStart..<index, in: markdown)
                }
                parenthesisDepth -= 1
                index = markdown.index(after: index)
            default:
                guard !markdown[index].isWhitespace else {
                    return NSRange(destinationStart..<index, in: markdown)
                }
                index = markdown.index(after: index)
            }
        }
        return nil
    }

    /// Computes the relative path from one file URL to another.
    static func relativePath(from source: URL, to destination: URL) -> String? {
        guard source.isFileURL, destination.isFileURL else { return nil }
        let sourceComponents = source.standardizedFileURL.pathComponents
        let destinationComponents = destination.standardizedFileURL.pathComponents
        let commonLength = zip(sourceComponents, destinationComponents)
            .prefix { $0.0 == $0.1 }
            .count
        let levelsUp = sourceComponents.count - commonLength - 1
        guard levelsUp >= 0 else { return nil }
        return (Array(repeating: "..", count: levelsUp)
            + Array(destinationComponents.dropFirst(commonLength)))
            .joined(separator: "/")
    }
}

nonisolated private struct MarkdownImageRangeCollector: MarkupWalker {
    let source: String
    let matchingSource: String
    private let lineStartOffsets: [Int]
    private(set) var ranges: [NSRange] = []

    init(source: String, matching matchingSource: String) {
        self.source = source
        self.matchingSource = matchingSource
        var offsets = [0]
        for (offset, byte) in source.utf8.enumerated() where byte == 0x0A {
            offsets.append(offset + 1)
        }
        lineStartOffsets = offsets
    }

    mutating func visitImage(_ image: Image) {
        guard let imageSource = image.source,
              MarkdownAssetResolution.encodedMarkdownPath(imageSource) == matchingSource,
              let sourceRange = image.range,
              let lower = index(for: sourceRange.lowerBound),
              let upper = index(for: sourceRange.upperBound),
              lower <= upper else { return }
        ranges.append(NSRange(lower..<upper, in: source))
    }

    private func index(for location: SourceLocation) -> String.Index? {
        guard location.line > 0,
              location.line <= lineStartOffsets.count,
              location.column > 0 else { return nil }
        let offset = lineStartOffsets[location.line - 1] + location.column - 1
        guard let utf8Index = source.utf8.index(
            source.utf8.startIndex,
            offsetBy: offset,
            limitedBy: source.utf8.endIndex
        ) else { return nil }
        return String.Index(utf8Index, within: source)
    }
}

/// Where a click on a link in the reader goes.
nonisolated enum MarkdownLinkTarget: Equatable {
    /// A place of this document: the id of an element, or the text of a
    /// heading as GitHub writes it in an address.
    case fragment(String)
    /// Another Markdown document, with the place in it if the link has one.
    case markdownFile(URL)
    /// Another file: the system opens it.
    case file(URL)
    /// An address that is no file of the document's folder.
    case external(URL)

    static func webAddress(forSelection text: String) -> String? {
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https", url.host?.isEmpty == false {
            return text
        }

        let address = "https://" + text
        guard let url = URL(string: address), url.user == nil, let host = url.host,
              let domain = host.wholeMatch(of: /(?:[a-zA-Z0-9-]+\.)+([a-zA-Z]{2,})/),
              !MarkdownFileTypes.openPanelExtensions.contains(domain.1.lowercased())
        else { return nil }
        return address
    }

    /// The address of a link as the page resolves it: against the folder
    /// of the document, which is the `<base>` of the web page. `nil` for
    /// text that is no address.
    static func url(forHref href: String, assetBase: URL?) -> URL? {
        let base = assetBase.map { MarkdownAssetResolution.baseHref(forFolder: $0) }
            ?? MarkdownAssetResolution.rootBaseHref
        guard let baseURL = URL(string: base) else { return nil }
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
    }

    /// Where a resolved address goes. `nil` for one that does nothing: a
    /// file address of a document with no folder, and the app's own
    /// vendor files, which are no files of the reader.
    static func resolve(_ url: URL, assetBase: URL?) -> MarkdownLinkTarget? {
        if let fragment = sameDocumentFragment(of: url, assetBase: assetBase) {
            return .fragment(fragment)
        }
        guard url.scheme == MarkdownAssetResolution.scheme else { return .external(url) }
        guard assetBase != nil,
              let file = MarkdownAssetResolution.fileURL(for: url) else { return nil }
        // fileURL(for:) works on the path alone and drops `#section`.
        return isMarkdownDocument(file) ? .markdownFile(reattachingFragment(of: url, to: file)) : .file(file)
    }

    static func isMarkdownDocument(_ url: URL) -> Bool {
        MarkdownFileTypes.extensions.contains(url.pathExtension.lowercased())
    }

    static func reattachingFragment(of source: URL, to target: URL) -> URL {
        // As it is in the address: `fragment` of the components would
        // encode an encoded fragment a second time ("caf%C3%A9").
        guard let fragment = URLComponents(url: source, resolvingAgainstBaseURL: true)?.percentEncodedFragment,
              !fragment.isEmpty,
              var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        else { return target }
        components.percentEncodedFragment = fragment
        return components.url ?? target
    }

    /// The fragment of an address that names a place of the document
    /// itself, or `nil` for an address of something else. An address
    /// that is only "#" has the empty fragment, which is the top of the
    /// page.
    static func sameDocumentFragment(of url: URL, assetBase: URL?) -> String? {
        guard let fragment = url.fragment?.removingPercentEncoding,
              url.query == nil else { return nil }

        if url.scheme == nil {
            return fragment
        }
        if url.scheme == "about", url.absoluteString.hasPrefix("about:blank#") {
            return fragment
        }
        if url.scheme == MarkdownAssetResolution.scheme,
           (url.host == nil || url.host == "") {
            // A fragment-only href resolves against the page <base>, which
            // names the document folder — so a URL whose path is the folder
            // itself (or the bare root when there is no folder) points back
            // at this document.
            if url.path.isEmpty || url.path == "/" {
                return fragment
            }
            if let folder = assetBase,
               droppingTrailingSlash(url.path) == droppingTrailingSlash(folder.standardizedFileURL.path) {
                return fragment
            }
        }
        return nil
    }

    private static func droppingTrailingSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
