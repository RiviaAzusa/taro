import AppKit
import WebKit

@MainActor
private final class MenuTarget: NSObject, NSMenuItemValidation {
    let editor: WebEditor
    var mode = "wysiwyg"
    var actions: [String] = []

    init(editor: WebEditor) { self.editor = editor }

    @objc func invoke(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        actions.append(id)
        guard id != "link", id != "save", ShortcutRegistry.byID[id]?.group == .format || id == "undo" || id == "redo" else { return }
        let (command, payload) = EditorCommandMapping.translate(id)
        editor.view.callAsyncJavaScript("return window.__taroEditor.execCommand(command, payload);",
                                       arguments: ["command": command, "payload": payload],
                                       in: nil, in: .page) { _ in }
    }

    @objc func editHistoryFromMenu(_ item: NSMenuItem) {
        invoke(item)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        mode == "wysiwyg" || menuItem.representedObject as? String == "save"
    }
}

private struct Chord {
    let binding: ShortcutBinding
    let keyCode: UInt16

    init(_ key: String, _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = .command) {
        binding = .init(key, modifiers)
        self.keyCode = keyCode
    }

    @MainActor
    func event(in window: NSWindow) throws -> NSEvent {
        let modifiers = binding.modifiers
        let shifted = ["7": "&", "8": "*"]
        let key = binding.key
        let characters = modifiers.contains(.shift) ? shifted[key] ?? key.uppercased() : key
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil,
                                          characters: characters, charactersIgnoringModifiers: characters,
                                          isARepeat: false, keyCode: keyCode) else {
            throw ProbeError("Could not create \(binding.display) event")
        }
        return event
    }
}

@main
struct KeyRoute {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] {
            print("Usage: keyroute [editor/dist]")
            return
        }
        runTool {
            guard args.count <= 1 else { throw ProbeError("Usage: keyroute [editor/dist]") }
            try verify(bundle: args.first ?? "editor/dist", app: NSApplication.shared)
        }
    }

    @MainActor
    private static func verify(bundle: String, app: NSApplication) throws {
        let viewport = try Viewport()
        let editor = try WebEditor(viewport: viewport, theme: "light", activationPolicy: .regular)
        app.finishLaunching()

        let window = NSWindow(contentRect: viewport.rect.offsetBy(dx: -30_000, dy: -30_000),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let surface = EditorSurfaceView(frame: viewport.rect)
        surface.addSubview(editor.view)
        surface.editorView = editor.view
        window.contentView = surface

        let suite = "TaroKeyRoute.\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw ProbeError("Cannot create shortcut store") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let menuBindings = ShortcutMenuBindings(store: store)
        let target = MenuTarget(editor: editor)
        let action = #selector(MenuTarget.invoke(_:))
        let format = menuBindings.makeFormatMenu(action: action, target: target)
        let controls = NSMenu(title: "Controls")
        for (name, selector) in [("save", "saveDocument:"), ("undo", "undo:"), ("redo", "redo:")] {
            let itemAction = name == "save" ? action : #selector(MenuTarget.editHistoryFromMenu(_:))
            let item = NSMenuItem(title: name, action: itemAction, keyEquivalent: "")
            item.target = target
            item.representedObject = name
            controls.addItem(item)
            menuBindings.attach(item, to: "system.\(selector)")
        }
        let shift: NSEvent.ModifierFlags = [.command, .shift]
        let option: NSEvent.ModifierFlags = [.command, .option]
        let documentKeys = [
            ("sidebar", Chord("e", 14, shift)), ("outline", Chord("d", 2, shift)),
            ("navigator", Chord("f", 3, shift)), ("searchDocument", Chord("p", 35)),
            ("revealFile", Chord("l", 37, option)), ("showInFinder", Chord("r", 15, option)),
            ("pinTab", Chord("p", 35, option)), ("exportPDF", Chord("e", 14, option)),
        ]
        for (id, _) in documentKeys {
            let item = controls.addItem(withTitle: id, action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = id
            menuBindings.attach(item, to: id)
        }
        let mainMenu = NSMenu()
        for menu in [NSMenu(title: "KeyRoute"), format, controls] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            mainMenu.addItem(item)
        }
        app.mainMenu = mainMenu

        window.makeKeyAndOrderFront(nil)
        app.activate()
        try editor.wait("active app and key window (macOS graphical login session required)") {
            if app.isActive && !window.isKeyWindow { window.makeKey() }
            return app.isActive && window.isKeyWindow
        }
        guard window.makeFirstResponder(editor.view), surface.ownsEditorFocus else {
            throw ProbeError("Cannot focus native editor view")
        }
        try editor.load(bundle: bundle, markdown: "Text", mode: "wysiwyg", theme: "light")
        _ = try editor.evaluate("""
        window.keyrouteEvents = [];
        document.addEventListener('keydown', event => window.keyrouteEvents.push(event.key), true);
        """)

        func focusEditor(selectText: Bool = false) throws {
            let focused = try editor.evaluate("""
            const element = document.querySelector('#source:not([hidden]), #editor:not([hidden]) .tiptap');
            if (!element) return false;
            if (!element.matches('textarea, [contenteditable=true]')) element.tabIndex = -1;
            element.focus();
            if (selectText) document.getSelection().selectAllChildren(element.querySelector('p'));
            return document.activeElement === element;
            """, arguments: ["selectText": selectText]) as? Bool
            guard focused == true else { throw ProbeError("Cannot focus DOM editor in \(target.mode) mode") }
        }
        try focusEditor(selectText: true)

        var matrix: [[String: Any]] = []
        func check(_ scenario: String, _ chord: Chord, action: String? = nil,
                   markdown expectedMarkdown: String? = nil, webHistory: Bool = false) throws {
            _ = try editor.evaluate("window.keyrouteEvents = [];")
            target.actions.removeAll()
            let active = app.isActive
            let key = window.isKeyWindow
            let focused = surface.ownsEditorFocus
            guard active, key, focused else {
                throw ProbeError("Lost editor focus for \(scenario): active=\(active) key=\(key) focused=\(focused)")
            }
            app.sendEvent(try chord.event(in: window))
            let state = try editor.evaluate("""
            await new Promise(resolve => setTimeout(resolve, 50));
            return { keys: window.keyrouteEvents, markdown: window.__taroEditor.getMarkdown() };
            """) as? [String: Any] ?? [:]
            let keys = state["keys"] as? [String] ?? []
            let markdown = state["markdown"] as? String ?? ""
            let deliveredByMenu = target.actions == (action.map { [$0] } ?? []) && (action == nil || keys.isEmpty)
            let deliveredByWeb = webHistory && target.actions.isEmpty && keys.count == 1
            matrix.append([
                "scenario": scenario, "shortcut": chord.binding.display, "mode": target.mode,
                "active": active, "keyWindow": key, "editorFocused": focused,
                "menuActions": target.actions, "domKeydowns": keys, "markdown": markdown,
                "expectedMarkdown": expectedMarkdown as Any? ?? NSNull(),
                "passed": (deliveredByMenu || deliveredByWeb) && (expectedMarkdown == nil || markdown == expectedMarkdown),
            ])
        }

        let bold = Chord("b", 11)
        let italic = Chord("i", 34)
        for (id, chord) in documentKeys {
            try check(id, chord, action: id, markdown: "Text")
        }
        try check("bold", bold, action: "bold", markdown: "**Text**")
        try check("undo", Chord("z", 6), action: "undo", markdown: "Text", webHistory: true)
        try check("redo", Chord("z", 6, shift), action: "redo", markdown: "**Text**", webHistory: true)
        try focusEditor(selectText: true)
        try check("italic", italic, action: "italic", markdown: "***Text***")
        let cases: [(String, Chord, String)] = [
            ("strikethrough", Chord("x", 7, shift), "~~Text~~"),
            ("code", Chord("m", 46, shift), "`Text`"),
            ("link", Chord("k", 40), "Text"),
            ("bulletList", Chord("8", 28, shift), "- Text"),
            ("orderedList", Chord("7", 26, shift), "1. Text"),
            ("taskList", Chord("l", 37), "- [ ] Text"),
            ("quote", Chord("'", 39), "> Text"),
            ("codeBlock", Chord("c", 8, option), "```\nText\n```"),
            ("save", Chord("s", 1), "Text"),
        ]
        func checkFormat(_ id: String, _ chord: Chord, expectedMarkdown: String) throws {
            try editor.loadDocument(markdown: "Text")
            try focusEditor(selectText: true)
            try check(id, chord, action: id, markdown: expectedMarkdown)
        }
        for (id, chord, expected) in cases {
            try checkFormat(id, chord, expectedMarkdown: expected)
        }
        try editor.loadDocument(markdown: "Text")
        try focusEditor()
        // Exercise the native key path without changing the user's pasteboard.
        _ = try editor.evaluate("""
        const original = document.execCommand.bind(document);
        document.execCommand = (name, ...args) => {
            if (name !== 'copy') return original(name, ...args);
            const data = new DataTransfer();
            document.dispatchEvent(new ClipboardEvent('copy', { clipboardData: data, cancelable: true }));
            window.keyrouteCopy = data.getData('text/plain');
            return true;
        };
        """)
        try check("copy block", Chord("c", 8), markdown: "Text")
        guard try editor.evaluate("return window.keyrouteCopy") as? String == "Text" else {
            throw ProbeError("Copy did not supply the current block")
        }
        try check("cut block", Chord("x", 7), markdown: "")
        try check("undo cut", Chord("z", 6), action: "undo", markdown: "Text", webHistory: true)
        _ = try editor.evaluate("delete document.execCommand")
        let headingKeys: [UInt16] = [18, 19, 20, 21, 23, 22]
        for (index, keyCode) in headingKeys.enumerated() {
            let level = index + 1
            try checkFormat("h\(level)", Chord(String(level), keyCode, option),
                            expectedMarkdown: "\(String(repeating: "#", count: level)) Text")
        }
        try editor.loadDocument(markdown: "# Text")
        try focusEditor()
        try check("h0", Chord("0", 29, option), action: "h0", markdown: "Text")

        func markdown() throws -> String {
            guard let result = try editor.evaluate("return window.__taroEditor.getMarkdown();") as? String else {
                throw ProbeError("Cannot read Markdown")
            }
            return result
        }
        try editor.loadDocument(markdown: "Text")
        try focusEditor(selectText: true)
        let rebound = Chord("b", 11, shift)
        guard store.apply(.binding(rebound.binding), to: "bold") == .allowed else {
            throw ProbeError("Cannot rebind Bold")
        }
        try check("rebound old key", bold, markdown: markdown())
        try focusEditor(selectText: true)
        try check("rebound new key", rebound, action: "bold", markdown: "**Text**")
        guard store.apply(.unbound, to: "bold") == .allowed else { throw ProbeError("Cannot clear Bold") }
        try check("unbound default key", bold, markdown: markdown())
        try check("unbound custom key", rebound, markdown: markdown())
        store.resetAll()
        for mode in ["readonly", "source"] {
            target.mode = mode
            _ = try editor.evaluate("return window.__taroEditor.setMode(mode);", arguments: ["mode": mode])
            try focusEditor()
            format.update()
            let disabled = format.items.filter { !$0.isSeparatorItem }.allSatisfy { !$0.isEnabled }
            matrix.append(["scenario": "format menu disabled", "mode": mode, "passed": disabled])
            try check("disabled bold", bold, markdown: markdown())
            try check("disabled italic", italic, markdown: markdown())
        }

        let passed = matrix.allSatisfy { $0["passed"] as? Bool == true }
        let json = try JSONSerialization.data(withJSONObject: ["passed": passed, "matrix": matrix],
                                              options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: json, as: UTF8.self))
        guard passed else {
            throw ProbeError("Shortcut route matrix failed")
        }
    }
}
