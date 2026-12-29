import Combine
import Foundation

@MainActor
final class SoftwareUpdateCoordinator: ObservableObject {
    static let shared = SoftwareUpdateCoordinator()

    struct Update {
        let version: String
        let releaseNotesURL: URL?
        let installNow: @MainActor () -> Void
    }

    enum State {
        case idle
        case readyToInstall(Update)
    }

    @Published private(set) var state: State = .idle
    private var announcedVersion: String?

    func ready(version: String, releaseNotesURL: URL?, installNow: @escaping @MainActor () -> Void) {
        state = .readyToInstall(Update(version: version, releaseNotesURL: releaseNotesURL,
                                       installNow: installNow))
    }

    var isReady: Bool {
        if case .readyToInstall = state { return true }
        return false
    }

    func reset() {
        state = .idle
    }

    func claimToast(for version: String) -> Bool {
        guard announcedVersion != version else { return false }
        announcedVersion = version
        return true
    }
}
