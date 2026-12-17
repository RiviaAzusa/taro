import Foundation

@main
struct Render {
    static func main() {
        let usage = """
        Usage: render [--allow-blank] <bundle-dir> <document.md> <output.png> [mode] [theme] [width] [height]
          mode:   wysiwyg (default), readonly or source
          theme:  light (default) or dark
          size:   viewport in points, default 900×700; PNG output is 2×
          --allow-blank: save snapshots with at most two effective colors
        """
        var args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] || args == ["-h"] {
            print(usage)
            return
        }
        let blankOption = args.firstIndex(of: "--allow-blank")
        if let blankOption {
            args.remove(at: blankOption)
        }
        runTool {
            guard (3...7).contains(args.count) else { throw ProbeError(usage) }
            let mode = args.count > 3 ? args[3] : "wysiwyg"
            let theme = args.count > 4 ? args[4] : "light"
            let width = args.count > 5 ? args[5] : "900"
            let height = args.count > 6 ? args[6] : "700"
            let markdown = try String(contentsOfFile: args[1], encoding: .utf8)
            let viewport = try Viewport(width: width, height: height)
            let editor = try WebEditor(viewport: viewport, theme: theme)
            try editor.load(bundle: args[0], markdown: markdown, mode: mode, theme: theme)
            print(try editor.snapshot(to: args[2], allowBlank: blankOption != nil))
        }
    }
}
