import AppKit
import WebKit

@main
struct PreviewProbe {
    static func main() async {
        do {
            try await run()
        } catch {
            print("Quick Look failed", error)
            exit(1)
        }
    }

    static func run() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let bundle = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Contents/Resources/EditorBundle")
        let controller = PreviewViewController()
        controller.pasteboard = NSPasteboard.withUniqueName()
        defer { controller.pasteboard.releaseGlobally() }
        controller.entryURL = bundle.appendingPathComponent("quick-look.html")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.copyItem(at: bundle.appendingPathComponent("sample-image.svg"),
                                         to: dir.appendingPathComponent("pic.svg"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 640),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentViewController = controller
        let web = controller.view.subviews.compactMap { $0 as? WKWebView }.first!
        let copy = controller.view.subviews.compactMap { $0 as? NSButton }.first!
        let settingsURL = dir.appendingPathComponent("settings.json")
        let settings = PreviewSettings(theme: "body { color: red; }", appearance: "light", zoom: 1.25)
        settings.publish(to: settingsURL)
        precondition(PreviewSettings.read(from: settingsURL) == settings)
        let responder = window.firstResponder
        let sample = """
        ---
        title: Taro
        ---

        # 你好

        ![local](pic.svg)

        ![external](https://example.invalid/pic.png)

        ```mermaid
        graph LR
          A --> B
        ```
        """
        var times = [Double]()
        for index in 0...100 {
            let file = dir.appendingPathComponent("document-\(index).md")
            let text = index == 1 ? sample : "# Document \(index)\r\n\r\n- [x] Done\r\n"
            try text.write(to: file, atomically: true, encoding: .utf8)
            let start = Date()
            try await controller.preparePreviewOfFile(at: file)
            while !copy.isEnabled && Date().timeIntervalSince(start) < 5 {
                try await Task.sleep(for: .milliseconds(1))
            }
            let duration = Date().timeIntervalSince(start) * 1000
            precondition(copy.isEnabled && !web.isHidden && window.firstResponder === responder)
            let title = try await web.evaluateJavaScript("document.querySelector('h1').textContent")
            precondition(title as? String == (index == 1 ? "你好" : "Document \(index)"))
            if index == 0 {
                print("First document ready in \(Int(duration)) ms")
            } else if index == 1 {
                try await checkContent(web)
            } else {
                times.append(duration)
            }
            if index == 1 || index == 100 {
                copy.performClick(nil)
                precondition(controller.pasteboard.string(forType: .string)?.utf8.elementsEqual(text.utf8) == true)
            }
        }
        let invalid = dir.appendingPathComponent("invalid.md")
        try Data([0xff, 0xfe, 0xff]).write(to: invalid)
        do {
            try await controller.preparePreviewOfFile(at: invalid)
            preconditionFailure("Expected UTF-8 decoding failure")
        } catch CocoaError.fileReadInapplicableStringEncoding {
            precondition(!copy.isEnabled && web.isHidden)
        }
        let large = dir.appendingPathComponent("large.md")
        try Data(repeating: 65, count: 3 * 1024 * 1024).write(to: large)
        try await controller.preparePreviewOfFile(at: large)
        precondition(!copy.isEnabled && web.isHidden)
        let scroll = controller.view.subviews.compactMap { $0 as? NSScrollView }.first
        precondition((scroll?.documentView as? NSTextView)?.isEditable == false)
        let sorted = times.sorted()
        print("Quick Look switches in ms, median \(sorted[sorted.count / 2]), P95 \(sorted[Int(Double(sorted.count) * 0.95)])")
    }

    static func checkContent(_ web: WKWebView) async throws {
        let blocked = try await web.callAsyncJavaScript("""
            return await new Promise(resolve => {
                document.addEventListener('securitypolicyviolation', event => {
                    if (event.violatedDirective === 'img-src') resolve(true);
                });
                const img = new Image();
                img.src = 'https://example.invalid/blocked.png';
                setTimeout(() => resolve(false), 1000);
            });
            """, arguments: [:], in: nil, contentWorld: .page)
        precondition(blocked as? Bool == true)
        for _ in 0..<100 {
            let ready = try await web.evaluateJavaScript("""
                !document.querySelector('.ProseMirror').isContentEditable &&
                document.querySelector('#source').readOnly &&
                document.querySelector('#frontmatter').innerText.includes('Taro') &&
                document.querySelector('img[alt="local"]')?.naturalWidth > 0 &&
                document.querySelector('img[alt="external"]')?.naturalWidth === 0 &&
                !!document.querySelector('.mermaid-preview svg')
                """)
            if ready as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        preconditionFailure("Expected read-only text, front matter, local image and Mermaid")
    }
}
