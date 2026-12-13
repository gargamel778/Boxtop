import Foundation

/// Type-to-select for the process table. A key selects the next process whose name starts with
/// that character, wrapping around at the end, so pressing it again moves on to the next one.
/// Keys typed in quick succession build a prefix instead ("saf" selects Safari), as in Finder.
///
/// Pure (no AppKit) so it can be unit tested: `ProcessOutline` passes in the rows in table order.
struct TypeSelect {
    typealias Row = (pid: Int32, name: String)

    /// Keys further apart than this start a new search.
    static let timeout: TimeInterval = 1

    private var typed = ""
    private var lastKeyTime = -TimeInterval.greatestFiniteMagnitude
    /// While cycling through one character: the processes visited so far. The table re-sorts on
    /// every update, so stepping down from the selected row alone would revisit some processes
    /// and skip others; this way each press reaches one that wasn't selected yet in this lap.
    private var visited = Set<Int32>()
    private var cycleKey: Character?
    /// The process this picked last. Any other selection (a click, the arrow keys) starts over.
    private var picked: Int32?

    /// Handles `text` typed at `time` (seconds on any monotonic clock) and returns the row to
    /// select, or nil to leave the selection alone.
    mutating func select(_ text: String, at time: TimeInterval, in rows: [Row], selected: Int?) -> Int? {
        if time - lastKeyTime > Self.timeout { typed = "" }
        lastKeyTime = time
        // A space can continue a name ("Safari Web Content") but never starts one.
        if typed.isEmpty, text.allSatisfy(\.isWhitespace) { return nil }
        typed += text.lowercased()
        guard !rows.isEmpty else { return nil }

        let selected = selected.flatMap { rows.indices.contains($0) ? $0 : nil }
        if selected.map({ rows[$0].pid }) != picked {
            visited = []
            cycleKey = nil
        }

        let pick: Int?
        if let key = typed.first, typed.allSatisfy({ $0 == key }) {
            pick = nextMatch(for: key, in: rows, after: selected)
        } else {
            // A longer prefix: the first match from the selected row on, so it stays put while
            // it still matches.
            pick = Self.firstMatch(for: typed, in: rows, from: selected ?? 0)
            if pick != nil {
                visited = []
                cycleKey = nil
            }
        }
        guard let pick else { return nil }
        picked = rows[pick].pid
        visited.insert(rows[pick].pid)
        return pick
    }

    /// Cycling through one character: the first match after the selected row (wrapping) that
    /// this lap hasn't visited yet; once all have been, the next lap starts.
    private mutating func nextMatch(for key: Character, in rows: [Row], after selected: Int?) -> Int? {
        let prefix = String(key)
        if cycleKey != key {
            cycleKey = key
            visited = []
            // A lap that starts on a match comes back to it only after every other match.
            if let selected, Self.matches(rows[selected].name, prefix) { visited.insert(rows[selected].pid) }
        }
        let start = selected ?? -1
        let matching = (1...rows.count).lazy
            .map { (start + $0) % rows.count }
            .filter { Self.matches(rows[$0].name, prefix) }
        guard let first = matching.first else { return nil }
        if let unvisited = matching.first(where: { !visited.contains(rows[$0].pid) }) { return unvisited }
        visited = []
        return first
    }

    private static func firstMatch(for prefix: String, in rows: [Row], from start: Int) -> Int? {
        (0..<rows.count).lazy.map { (start + $0) % rows.count }.first { matches(rows[$0].name, prefix) }
    }

    /// Case- and diacritic-insensitive: "s" matches "Safari", "e" matches "École".
    static func matches(_ name: String, _ prefix: String) -> Bool {
        name.range(of: prefix, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
    }
}
