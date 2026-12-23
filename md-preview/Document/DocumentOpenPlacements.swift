import AppKit

@MainActor
final class DocumentOpenPlacements {
    private static let requestLifetime: Duration = .seconds(300)

    enum Strategy: Equatable {
        case currentTab
        case newTab
        case newWindow
    }

    final class Request {
        let url: URL
        let strategy: Strategy
        let newlyCreated: Bool
        let expiresAt: ContinuousClock.Instant
        private(set) weak var host: NSWindow?

        init(url: URL, strategy: Strategy, host: NSWindow?, newlyCreated: Bool,
             expiresAt: ContinuousClock.Instant) {
            self.url = url
            self.strategy = strategy
            self.host = host
            self.newlyCreated = newlyCreated
            self.expiresAt = expiresAt
        }
    }

    private var pending: [URL: [Request]] = [:]

    func enqueue(url: URL, strategy: Strategy, host: NSWindow?,
                 newlyCreated: Bool = false, at now: ContinuousClock.Instant = .now) -> Request {
        pending = pending.compactMapValues { requests in
            let active = requests.filter { $0.expiresAt > now }
            return active.isEmpty ? nil : active
        }
        let key = Self.key(for: url)
        let request = Request(url: key, strategy: strategy, host: host,
                              newlyCreated: newlyCreated, expiresAt: now + Self.requestLifetime)
        pending[key, default: []].append(request)
        return request
    }

    func consume(for url: URL, at now: ContinuousClock.Instant = .now) -> Request? {
        let key = Self.key(for: url)
        pending[key]?.removeAll { $0.expiresAt <= now }
        guard let request = pending[key]?.first else {
            pending[key] = nil
            return nil
        }
        finish(request)
        return request
    }

    func finish(_ request: Request) {
        pending[request.url]?.removeAll { $0 === request }
        if pending[request.url]?.isEmpty == true { pending[request.url] = nil }
    }

    private static func key(for url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}
