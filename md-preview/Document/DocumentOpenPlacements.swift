import AppKit

@MainActor
final class DocumentOpenPlacements {
    enum Strategy: Equatable {
        case currentTab
        case newTab
        case newWindow
    }

    final class Request {
        let url: URL
        let strategy: Strategy
        private(set) weak var host: NSWindow?

        init(url: URL, strategy: Strategy, host: NSWindow?) {
            self.url = url
            self.strategy = strategy
            self.host = host
        }
    }

    private var pending: [URL: [Request]] = [:]

    func enqueue(url: URL, strategy: Strategy, host: NSWindow?) -> Request {
        let key = Self.key(for: url)
        let request = Request(url: key, strategy: strategy, host: host)
        pending[key, default: []].append(request)
        return request
    }

    func consume(for url: URL) -> Request? {
        guard let request = pending[Self.key(for: url)]?.first else { return nil }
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
