//
//  MarkdownAssetURL.swift
//  md-preview
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Path logic for the `md-asset` custom scheme, shared by the scheme
/// handler (asset serving) and the editor bridge (link
/// clicks). WebKit-free so it can be unit-tested in the SPM helper package.
///
/// The rendered page's `<base>` mirrors the document folder's absolute
/// filesystem path, so WebKit resolves relative references — including
/// `../` links into parent folders — before they ever reach the app. An
/// `md-asset` URL's path therefore *is* the absolute path of the file it
/// names. Reads outside the document folder are covered by the app's
/// read-only absolute-path sandbox exception, which is why the handler
/// serves only what `servableFile(for:)` allows.
nonisolated enum MarkdownAssetResolution {

    static let scheme = "md-asset"

    static let rootBaseHref = "\(scheme):///"

    /// `<base href>` value for a document folder: an `md-asset` URL whose
    /// percent-encoded path mirrors the folder's absolute path, with a
    /// trailing slash so relative references resolve inside the folder and
    /// `../` has room to climb before hitting the URL root.
    static func baseHref(forFolder folder: URL) -> String {
        var components = URLComponents()
        components.scheme = scheme
        components.host = ""
        var path = folder.standardizedFileURL.path
        if !path.hasSuffix("/") { path.append("/") }
        components.path = path
        return components.string ?? rootBaseHref
    }

    /// Maps an `md-asset://…` URL to the file it names. Returns `nil` for
    /// other schemes, for URLs with a host (well-formed `md-asset` URLs have
    /// none — this keeps protocol-relative references like `//host/pic.png`
    /// from aliasing local files), and for paths that don't name a
    /// filesystem location (empty, or the bare root).
    static func fileURL(for assetURL: URL) -> URL? {
        guard assetURL.scheme == scheme else { return nil }
        if let host = assetURL.host, !host.isEmpty { return nil }
        let path = assetURL.path
        guard path.count > 1, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    // MARK: - What the page may load

    /// Serves media types to the editor. Link navigation is handled by AppKit.
    ///
    /// Symbolic links are followed first, so `pic.png -> ~/.ssh/id_ed25519`
    /// is judged by its target. A file without a media extension passes only
    /// when its header decodes as an image, which is read before the file is.
    static func servableFile(for assetURL: URL) -> (url: URL, type: UTType)? {
        guard let file = fileURL(for: assetURL)?.resolvingSymlinksInPath(),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        else { return nil }
        if let type = UTType(filenameExtension: file.pathExtension),
           [.image, .audiovisualContent, .pdf].contains(where: type.conforms(to:)) {
            return (file, type)
        }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String)
        else { return nil }
        return (file, type)
    }
}
