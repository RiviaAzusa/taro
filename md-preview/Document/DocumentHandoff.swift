import Foundation

nonisolated enum DocumentHandoff: Equatable {
    case stop
    case save
    case open(URL)
    case embed(URL, String)

    static func prepare(snapshot: EditorMarkdownSnapshot, fileURL: URL?, baseline: String?,
                        embed: Bool) -> Self {
        guard case .ready(let markdown) = snapshot else { return .stop }
        guard let fileURL else { return .save }
        if embed { return .embed(fileURL, markdown) }
        guard let baseline, baseline.utf8.elementsEqual(markdown.utf8) else { return .save }
        return .open(fileURL)
    }
}
