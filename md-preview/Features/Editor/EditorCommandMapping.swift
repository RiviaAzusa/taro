enum EditorCommandMapping {
    static func translate(_ nativeCommand: String) -> (command: String, payload: [String: Int]) {
        switch nativeCommand {
        case "strikethrough": return ("strike", [:])
        case "quote": return ("blockquote", [:])
        case "code": return ("inlineCode", [:])
        default:
            if nativeCommand.hasPrefix("h"), let level = Int(nativeCommand.dropFirst()), (0...6).contains(level) {
                return ("heading", ["level": level])
            }
            return (nativeCommand, [:])
        }
    }
}
