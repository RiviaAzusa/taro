import AppKit
import ApplicationServices

private struct Shortcut: Hashable {
    let key: String
    let modifiers: Int
}

@main
struct AXMenu {
    static func main() {
        let usage = """
        Usage: axmenu [--pid <pid> | --app <name>] [--check-shortcuts]
          Default target is the running Taro app. Accessibility permission is required.
          Shortcut modifiers use AXMenuItemCmdModifiers bits (0 means Command).
          Conflict mode prints shared shortcuts and exits nonzero if any are found.
        """
        var args = CommandLine.arguments.dropFirst()
        if args.count == 1 && (args.first == "--help" || args.first == "-h") {
            print(usage)
            return
        }
        runTool {
            var pid: pid_t?
            var appName: String?
            var check = false
            while let option = args.popFirst() {
                switch option {
                case "--pid":
                    guard appName == nil, let value = args.popFirst(),
                          let number = pid_t(value), number > 0 else { throw ProbeError(usage) }
                    pid = number
                case "--app":
                    guard pid == nil, let value = args.popFirst(), !value.isEmpty else {
                        throw ProbeError(usage)
                    }
                    appName = value
                case "--check-shortcuts": check = true
                default: throw ProbeError("Unknown option: \(option)\n\(usage)")
                }
            }
            guard AXIsProcessTrusted() else {
                throw ProbeError("Accessibility permission required. Enable it for your terminal or runner in System Settings.")
            }
            let name = appName ?? "Taro"
            let target: NSRunningApplication
            if let pid {
                guard let process = NSRunningApplication(processIdentifier: pid), !process.isTerminated else {
                    throw ProbeError("No running application with PID \(pid)")
                }
                target = process
            } else {
                let matches = NSWorkspace.shared.runningApplications.filter {
                    $0.localizedName == name || $0.executableURL?.lastPathComponent == name
                }
                guard let process = matches.first else { throw ProbeError("\(name) is not running") }
                guard matches.count == 1 else {
                    let pids = matches.map { String($0.processIdentifier) }.joined(separator: ", ")
                    throw ProbeError("Multiple \(name) instances (\(pids)); select one with --pid")
                }
                target = process
            }
            let app = AXUIElementCreateApplication(target.processIdentifier)
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value)
            guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
                throw ProbeError("Cannot read menu bar for PID \(target.processIdentifier) (AX error \(status.rawValue))")
            }
            let menuBar = value as! AXUIElement
            var shortcuts: [Shortcut: [String]] = [:]
            func walk(_ element: AXUIElement, path: [String], depth: Int) throws {
                let title = attribute(element, kAXTitleAttribute) as? String ?? ""
                let role = attribute(element, kAXRoleAttribute) as? String ?? ""
                let currentPath = title.isEmpty ? path : path + [title]
                let key = shortcutKey(element)
                let modifiers = attribute(element, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
                let mark = attribute(element, kAXMenuItemMarkCharAttribute) as? String ?? ""
                let enabled = (attribute(element, kAXEnabledAttribute) as? Bool).map(String.init) ?? "-"
                if !key.isEmpty {
                    shortcuts[Shortcut(key: key, modifiers: modifiers), default: []]
                        .append(currentPath.joined(separator: " › "))
                }
                if !check && role != kAXMenuRole && role != kAXMenuBarRole {
                    let indent = String(repeating: "  ", count: depth)
                    print("\(indent)\(title.isEmpty ? "—" : title) key=\(key.debugDescription) modifiers=\(modifiers) mark=\(mark.debugDescription) enabled=\(enabled)")
                }
                let childDepth = role == kAXMenuRole || role == kAXMenuBarRole ? depth : depth + 1
                var children: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
                switch result {
                case .success:
                    for child in children as? [AXUIElement] ?? [] {
                        try walk(child, path: currentPath, depth: childDepth)
                    }
                case .noValue, .attributeUnsupported: break
                default:
                    throw ProbeError("Cannot read children of \(currentPath.joined(separator: " › ")) (AX error \(result.rawValue))")
                }
            }
            try walk(menuBar, path: [], depth: 0)
            if check {
                let conflicts = shortcuts.filter { $0.value.count > 1 }
                for (shortcut, items) in conflicts.sorted(by: {
                    ($0.key.key, $0.key.modifiers) < ($1.key.key, $1.key.modifiers)
                }) {
                    print("key=\(shortcut.key.debugDescription) modifiers=\(shortcut.modifiers): \(items.joined(separator: " | "))")
                }
                guard conflicts.isEmpty else { throw ProbeError("\(conflicts.count) shortcut conflicts") }
                print("No conflicts among \(shortcuts.count) shortcuts")
            }
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func shortcutKey(_ element: AXUIElement) -> String {
        if let char = attribute(element, kAXMenuItemCmdCharAttribute) as? String, !char.isEmpty {
            return char.lowercased()
        }
        if let glyph = attribute(element, kAXMenuItemCmdGlyphAttribute) as? Int, glyph != 0 {
            return "glyph:\(glyph)"
        }
        if let code = attribute(element, kAXMenuItemCmdVirtualKeyAttribute) as? Int {
            return "virtual-key:\(code)"
        }
        return ""
    }
}
