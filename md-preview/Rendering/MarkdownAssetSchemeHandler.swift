//
//  MarkdownAssetSchemeHandler.swift
//  md-preview
//

import Foundation
import UniformTypeIdentifiers
import WebKit

/// Custom URL scheme handler that serves local files to the preview page.
/// Request URLs carry the file's absolute filesystem path (the page's
/// `<base>` mirrors the document folder — see `MarkdownAssetResolution`),
/// so links and images may reference parent folders. The host process has
/// read access, so FileManager reads succeed even though the WKWebView's
/// content process is sandboxed separately. That access covers the whole
/// disk, so user files go through `MarkdownAssetResolution.servableFile`.
nonisolated final class MarkdownAssetScheme: NSObject, WKURLSchemeHandler {

    nonisolated static let scheme = MarkdownAssetResolution.scheme
    private let queue = DispatchQueue(label: "dev.azusa.taro.asset-scheme", qos: .userInitiated)
    private let lock = NSLock()
    private let tasks = TaskRegistry()
    private var _baseURL: URL?

    func setBaseURL(_ url: URL?) {
        lock.lock(); defer { lock.unlock() }
        _baseURL = url
    }

    private func currentBaseURL() -> URL? {
        lock.lock(); defer { lock.unlock() }
        return _baseURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let request = urlSchemeTask.request
        let base = currentBaseURL()
        let wrapper = TaskWrapper(task: urlSchemeTask)
        let taskRegistry = tasks
        taskRegistry.insert(wrapper)

        queue.async {
            defer { taskRegistry.remove(wrapper) }
            guard let requestURL = request.url else {
                wrapper.fail(with: URLError(.badURL))
                return
            }

            guard base != nil,
                  let file = MarkdownAssetResolution.servableFile(for: requestURL) else {
                wrapper.fail(with: URLError(.badURL))
                return
            }
            guard let data = try? Data(contentsOf: file.url) else {
                wrapper.fail(with: URLError(.fileDoesNotExist))
                return
            }
            Self.respond(with: data, mimeType: Self.mimeType(file.type), requestURL: requestURL, task: wrapper)
        }
    }

    private nonisolated static func respond(with data: Data,
                                            mimeType mime: String,
                                            requestURL: URL,
                                            task: TaskWrapper) {
        let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": mime,
                "Content-Length": String(data.count),
                "Access-Control-Allow-Origin": "*"
            ]
        ) ?? URLResponse(url: requestURL,
                         mimeType: mime,
                         expectedContentLength: data.count,
                         textEncodingName: nil)
        task.receive(response)
        task.receive(data)
        task.finish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        tasks.stop(urlSchemeTask)
    }

    // `WKURLSchemeTask` is an Objective-C protocol without useful Sendable
    // annotations. The handler immediately moves work onto its private serial
    // queue and reports results for the same task from there, which matches
    // WKURLSchemeHandler's callback-style contract.
    private final class TaskWrapper: @unchecked Sendable {
        let task: any WKURLSchemeTask
        private let gate = URLSchemeTaskCallbackGate()

        init(task: any WKURLSchemeTask) {
            self.task = task
        }

        var identifier: ObjectIdentifier {
            ObjectIdentifier(task as AnyObject)
        }

        func receive(_ response: URLResponse) {
            gate.performIfActive { task.didReceive(response) }
        }

        func receive(_ data: Data) {
            gate.performIfActive { task.didReceive(data) }
        }

        func finish() {
            gate.performIfActive { task.didFinish() }
        }

        func fail(with error: Error) {
            gate.performIfActive { task.didFailWithError(error) }
        }

        func stop() {
            gate.stop()
        }
    }

    private final class TaskRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var tasks: [ObjectIdentifier: TaskWrapper] = [:]

        func insert(_ task: TaskWrapper) {
            lock.lock()
            tasks[task.identifier] = task
            lock.unlock()
        }

        func remove(_ task: TaskWrapper) {
            lock.lock()
            tasks.removeValue(forKey: task.identifier)
            lock.unlock()
        }

        func stop(_ task: any WKURLSchemeTask) {
            lock.lock()
            let wrapper = tasks[ObjectIdentifier(task as AnyObject)]
            lock.unlock()
            wrapper?.stop()
        }
    }

    private nonisolated static func mimeType(_ type: UTType?) -> String {
        type?.preferredMIMEType ?? "application/octet-stream"
    }
}
