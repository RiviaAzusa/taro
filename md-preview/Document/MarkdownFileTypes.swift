import Foundation

nonisolated enum MarkdownFileTypes {
    static let extensions: Set<String> = {
        #if SWIFT_PACKAGE
        let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let info = NSDictionary(contentsOf: root.appendingPathComponent("Info.plist")) as? [String: Any]
        #else
        let info = Bundle.main.infoDictionary
        #endif
        let documents = info?["CFBundleDocumentTypes"] as? [[String: Any]]
        let identifiers = Set(documents?.first { $0["CFBundleTypeName"] as? String == "Markdown Document" }?["LSItemContentTypes"] as? [String] ?? [])
        var result = Set<String>()
        for key in ["UTImportedTypeDeclarations", "UTExportedTypeDeclarations"] {
            for declaration in info?[key] as? [[String: Any]] ?? [] {
                guard let id = declaration["UTTypeIdentifier"] as? String, identifiers.contains(id),
                      let tags = declaration["UTTypeTagSpecification"] as? [String: Any],
                      let names = tags["public.filename-extension"] as? [String] else { continue }
                result.formUnion(names)
            }
        }
        return result
    }()

    static let openPanelExtensions = extensions.union(["txt"])
}
