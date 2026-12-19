import Foundation

/// Only the resolved reading preferences cross the app/extension boundary.
struct PreviewSettings: Codable, Equatable {
    var theme = ""
    var layout = ""
    var appearance = "automatic"
    var zoom = 1.0
    var wrapCode = false
    var language = Locale.preferredLanguages.first ?? "en"

    static var location: URL? {
        #if DEBUG
        let name = "Reading-Debug.json"
        #else
        let name = "Reading.json"
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.azusa.taro")?
            .appendingPathComponent(name)
    }

    static func read(from url: URL? = location) -> Self {
        guard let url, let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }

    func publish(to url: URL? = location) {
        guard let url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
