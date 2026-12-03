import AppKit

private enum Action {
    case key(UInt16, String)
    case ime(String, String)
    case evaluate(String)
    case script(String)
}

@main
struct BridgeProbe {
    static func main() {
        let usage = """
        Usage: bridge-probe <bundle-dir> [options]
          --markdown <file>         Initial UTF-8 Markdown (default: empty)
          --mode <mode>             wysiwyg (default), readonly or source
          --theme <theme>           light (default) or dark
          --width <points>          Viewport width (default: 900)
          --height <points>         Viewport height (default: 700)
          --key <code> <chars>      Send native keyDown/keyUp (e.g. 6 z)
          --ime <marked> <commit>   Mark and commit text through NSTextInputClient
          --eval <expression>       Evaluate a JavaScript expression
          --script <file>           Run a UTF-8 JavaScript function body; use return for a result
          --snapshot <output.png>   Save a 2× editor snapshot
          --allow-blank             Save snapshots with at most two effective colors
        Actions run in argument order. stdout contains JSON with state, markdown, events
        and the last eval/script result, when supplied.
        """
        var args = CommandLine.arguments.dropFirst()
        if args.count == 1 && (args.first == "--help" || args.first == "-h") {
            print(usage)
            return
        }
        runTool {
            func value(for option: String) throws -> String {
                guard let value = args.popFirst() else { throw ProbeError("Missing value for \(option)") }
                return value
            }

            guard let bundle = args.popFirst(), !bundle.hasPrefix("--") else {
                throw ProbeError(usage)
            }
            var markdown = ""
            var mode = "wysiwyg"
            var theme = "light"
            var width = "900"
            var height = "700"
            var snapshot: String?
            var allowBlank = false
            var actions: [Action] = []
            while let option = args.popFirst() {
                switch option {
                case "--markdown":
                    markdown = try String(contentsOfFile: value(for: option), encoding: .utf8)
                case "--mode": mode = try value(for: option)
                case "--theme": theme = try value(for: option)
                case "--width": width = try value(for: option)
                case "--height": height = try value(for: option)
                case "--snapshot": snapshot = try value(for: option)
                case "--allow-blank": allowBlank = true
                case "--eval": actions.append(.evaluate(try value(for: option)))
                case "--script": actions.append(.script(try value(for: option)))
                case "--ime": actions.append(.ime(try value(for: option), try value(for: option)))
                case "--key":
                    guard let code = UInt16(try value(for: option)) else {
                        throw ProbeError("--key expects a numeric macOS virtual key code")
                    }
                    actions.append(.key(code, try value(for: option)))
                default: throw ProbeError("Unknown option: \(option)\n\(usage)")
                }
            }

            let viewport = try Viewport(width: width, height: height)
            let editor = try WebEditor(viewport: viewport, theme: theme)
            let window = NSWindow(contentRect: viewport.rect, styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
            window.contentView = editor.view
            try editor.load(bundle: bundle, markdown: markdown, mode: mode, theme: theme)
            guard window.makeFirstResponder(editor.view) else {
                throw ProbeError("WKWebView did not become first responder")
            }
            _ = try editor.evaluate("document.querySelector('.tiptap, textarea')?.focus();")

            var evalResult: Any?
            for action in actions {
                switch action {
                case let .key(code, characters):
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        guard let event = NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil,
                            characters: characters, charactersIgnoringModifiers: characters,
                            isARepeat: false, keyCode: code
                        ) else { throw ProbeError("Cannot create native key event") }
                        window.sendEvent(event)
                    }
                    // WebKit handles keyDown asynchronously, including its DOM default action.
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
                case let .ime(marked, commit):
                    guard let client = editor.view as? NSTextInputClient else {
                        throw ProbeError("WKWebView does not implement NSTextInputClient")
                    }
                    let start = editor.events.count
                    let replacement = NSRange(location: NSNotFound, length: 0)
                    client.setMarkedText(marked, selectedRange: NSRange(location: 0, length: marked.utf16.count),
                                         replacementRange: replacement)
                    try editor.wait("IME composition start") {
                        hasCompositionEvent(editor.events.dropFirst(start), composing: true)
                    }
                    client.insertText(commit, replacementRange: replacement)
                    try editor.wait("IME composition commit") {
                        hasCompositionEvent(editor.events.dropFirst(start), composing: false)
                    }
                case let .evaluate(expression):
                    evalResult = try editor.evaluate("return (\(expression));")
                case let .script(file):
                    evalResult = try editor.evaluate(String(contentsOfFile: file, encoding: .utf8))
                }
            }
            guard var result = try editor.evaluate("""
                return {
                    state: window.__taroEditor.getState(),
                    markdown: window.__taroEditor.getMarkdown()
                };
                """) as? [String: Any] else {
                throw ProbeError("Cannot read editor state")
            }
            result["events"] = editor.events
            result["evalResult"] = evalResult
            if let snapshot {
                // Preserve the native responder chain through all actions; the
                // windowless snapshot path draws even when the window is hidden.
                window.contentView = nil
                FileHandle.standardError.write(Data("\(try editor.snapshot(to: snapshot, allowBlank: allowBlank))\n".utf8))
            }
            let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: json, as: UTF8.self))
        }
    }

    private static func hasCompositionEvent(_ events: ArraySlice<[String: Any]>, composing: Bool) -> Bool {
        events.contains {
            $0["type"] as? String == "compositionChanged" &&
                ($0["payload"] as? [String: Any])?["isComposing"] as? Bool == composing
        }
    }
}
