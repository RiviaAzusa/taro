import Foundation

@main
struct CheckPNG {
    static func main() {
        runTool {
            for path in CommandLine.arguments.dropFirst() {
                let image = try pngImage(at: URL(fileURLWithPath: path))
                let colors = try distinctColors(in: image, limit: 3)
                guard colors > 2 else {
                    throw ProbeError("疑似空白截图（distinctColors=\(colors)）：\(path)。如需保留空白图，可用 --allow-blank 跳过检查。")
                }
            }
        }
    }
}
