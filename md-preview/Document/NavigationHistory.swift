import Foundation

enum NavigationHistory {
    static func restore<Entry>(steps: Int, departed: Entry, from source: inout [Entry],
                               to destination: inout [Entry], matches: (Entry) -> Bool) -> Entry? {
        guard steps > 0, steps <= source.count, matches(source[source.count - steps]) else { return nil }
        destination.append(departed)
        destination.append(contentsOf: source.suffix(steps - 1).reversed())
        if destination.count > 100 { destination.removeFirst(destination.count - 100) }
        source.removeLast(steps - 1)
        return source.removeLast()
    }
}
