//
//  MarkdownFrontmatter.swift
//  md-preview
//

import Foundation

// Strip the envelope for native Markdown counts and the fallback outline.
nonisolated enum MarkdownFrontmatter {

    enum Format {
        case yaml
        case toml
    }

    static func split(_ markdown: String) -> (raw: String?, format: Format?, body: String, bodyLineOffset: Int) {
        let stripped = markdown.first == "\u{FEFF}" ? String(markdown.dropFirst()) : markdown
        let firstLineEnd = stripped.firstIndex(where: \.isNewline) ?? stripped.endIndex
        guard let delimiter = Delimiter(openingLine: String(stripped[..<firstLineEnd]))
        else { return (nil, nil, markdown, 0) }

        var lines: [String] = []
        stripped.enumerateLines { line, _ in lines.append(line) }

        guard let close = lines.dropFirst().firstIndex(where: {
            delimiter.closes($0)
        }) else { return (nil, nil, markdown, 0) }

        let raw = lines[1..<close].joined(separator: "\n")
        let body = lines[(close + 1)...].joined(separator: "\n")
        return (raw, delimiter.format, body, close + 1)
    }

    private enum Delimiter {
        case yaml
        case toml

        var format: Format {
            switch self {
            case .yaml: .yaml
            case .toml: .toml
            }
        }

        init?(openingLine: String) {
            switch openingLine.trimmingCharacters(in: .whitespaces) {
            case "---":
                self = .yaml
            case "+++":
                self = .toml
            default:
                return nil
            }
        }

        func closes(_ line: String) -> Bool {
            switch self {
            case .yaml:
                guard let end = line.lastIndex(where: { !$0.isWhitespace }) else { return false }
                let trimmed = line[...end]
                return trimmed == "---" || trimmed == "..."
            case .toml:
                return line.trimmingCharacters(in: .whitespaces) == "+++"
            }
        }
    }
}
