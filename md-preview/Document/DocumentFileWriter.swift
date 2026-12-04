import Foundation

struct DocumentFileWriter {
    enum Baseline {
        case markdown(String)
        case missing
        /// The user chose this destination and confirmed any replacement in NSSavePanel.
        case savePanelDestination
    }

    enum Result {
        case saved
        case changed(String)
        case missing
        case failed(Failure)
    }

    struct Failure {
        enum Kind: Equatable {
            case permission
            case outOfSpace
            case io
        }

        let error: NSError

        var kind: Kind {
            var current: NSError? = error
            while let error = current {
                switch (error.domain, error.code) {
                case (NSCocoaErrorDomain, CocoaError.fileReadNoPermission.rawValue),
                     (NSCocoaErrorDomain, CocoaError.fileWriteNoPermission.rawValue),
                     (NSPOSIXErrorDomain, Int(EACCES)),
                     (NSPOSIXErrorDomain, Int(EPERM)):
                    return .permission
                case (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue),
                     (NSPOSIXErrorDomain, Int(ENOSPC)),
                     (NSPOSIXErrorDomain, Int(EDQUOT)):
                    return .outOfSpace
                default:
                    current = error.userInfo[NSUnderlyingErrorKey] as? NSError
                }
            }
            return .io
        }
    }

    private let replace: (Data, URL) throws -> Void

    init(replace: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.replace = replace
    }

    static func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let lhs = lhs.standardizedFileURL.resolvingSymlinksInPath()
        let rhs = rhs.standardizedFileURL.resolvingSymlinksInPath()
        if lhs == rhs { return true }
        guard let lhsID = try? lhs.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let rhsID = try? rhs.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { return false }
        return lhsID.isEqual(rhsID)
    }

    func commit(_ markdown: String, to url: URL, expecting baseline: Baseline,
                presenter: NSFilePresenter? = nil, excluding originalURL: URL? = nil) -> Result {
        var coordinationError: NSError?
        var result: Result?
        // Cooperating writers wait until both the baseline check and replacement finish.
        let coordinator = NSFileCoordinator(filePresenter: presenter)
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            if let originalURL, Self.isSameFile(target, originalURL) {
                result = .failed(Failure(error: CocoaError(.fileWriteFileExists) as NSError))
                return
            }
            result = write(markdown, to: target, expecting: baseline)
        }
        return result ?? .failed(Failure(error: coordinationError ?? CocoaError(.fileWriteUnknown) as NSError))
    }

    private func write(_ markdown: String, to target: URL, expecting baseline: Baseline) -> Result {
        do {
            switch baseline {
            case .savePanelDestination:
                break
            case .markdown, .missing:
                let disk: Data?
                do {
                    disk = try Data(contentsOf: target)
                } catch CocoaError.fileReadNoSuchFile {
                    disk = nil
                } catch CocoaError.fileNoSuchFile {
                    disk = nil
                }
                switch (baseline, disk) {
                case (.markdown, nil):
                    return .missing
                case (.missing, nil):
                    break
                case (.markdown(let expected), let bytes?) where bytes == Data(expected.utf8):
                    break
                case (_, let bytes?):
                    guard let text = String(validating: bytes, as: UTF8.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    return .changed(text)
                default:
                    break
                }
            }
            try replace(Data(markdown.utf8), target)
            return .saved
        } catch {
            return .failed(Failure(error: error as NSError))
        }
    }
}
