import Foundation

struct SlashSnippetSetting: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var text: String

    init(id: UUID = UUID(), name: String = "", text: String = "") {
        self.id = id
        self.name = name
        self.text = text
    }
}

struct SlashCommandsSetting: Equatable, Codable, Sendable {
    static let defaultsKey = "MarkdownPreview.slashCommands"
    static let defaultDateFormat = "yyyy-MM-dd"
    static let defaultTimeFormat = "HH:mm"

    var dateFormat = Self.defaultDateFormat
    var timeFormat = Self.defaultTimeFormat
    var snippets: [SlashSnippetSetting] = []

    private enum CodingKeys: String, CodingKey {
        case dateFormat, timeFormat, snippets
    }

    init(dateFormat: String = Self.defaultDateFormat,
         timeFormat: String = Self.defaultTimeFormat,
         snippets: [SlashSnippetSetting] = []) {
        self.dateFormat = Self.normalizedFormat(dateFormat, fallback: Self.defaultDateFormat)
        self.timeFormat = Self.normalizedFormat(timeFormat, fallback: Self.defaultTimeFormat)
        self.snippets = snippets
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        dateFormat = Self.normalizedFormat(try values.decodeIfPresent(String.self, forKey: .dateFormat)
            ?? Self.defaultDateFormat, fallback: Self.defaultDateFormat)
        timeFormat = Self.normalizedFormat(try values.decodeIfPresent(String.self, forKey: .timeFormat)
            ?? Self.defaultTimeFormat, fallback: Self.defaultTimeFormat)
        snippets = try values.decodeIfPresent([SlashSnippetSetting].self, forKey: .snippets) ?? []
    }

    static func normalizedFormat(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    static func read(from defaults: UserDefaults?) -> Self {
        guard let data = defaults?.data(forKey: defaultsKey),
              let stored = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return stored
    }

    static func write(_ setting: Self, to defaults: UserDefaults?) {
        guard let defaults, let data = try? JSONEncoder().encode(setting) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    var bridgeValue: [String: Any] {
        [
            "dateFormat": Self.normalizedFormat(dateFormat, fallback: Self.defaultDateFormat),
            "timeFormat": Self.normalizedFormat(timeFormat, fallback: Self.defaultTimeFormat),
            "snippets": snippets.map { ["name": $0.name, "text": $0.text] },
        ]
    }
}
