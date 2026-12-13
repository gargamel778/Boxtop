import Testing
@testable import Boxtop

@Suite struct TypeSelectTests {
    private func rows(_ names: [String]) -> [TypeSelect.Row] {
        names.enumerated().map { (pid: Int32($0.offset + 100), name: $0.element) }
    }

    /// Presses `keys` one at a time, `gap` seconds apart, selecting each result like the table
    /// does. Returns the names selected after each press (nil: the selection didn't move).
    private func press(_ keys: String, in table: [TypeSelect.Row], from start: Int? = nil,
                       gap: Double = 2, typeSelect: inout TypeSelect) -> [String?] {
        var selected = start
        var time = 1000.0
        return keys.map { key in
            time += gap
            let pick = typeSelect.select(String(key), at: time, in: table, selected: selected)
            if let pick { selected = pick }
            return pick.map { table[$0].name }
        }
    }

    @Test func keySelectsNextMatchAfterSelectionAndWraps() {
        let table = rows(["Safari", "Finder", "sshd", "Mail", "Spotlight"])
        var typeSelect = TypeSelect()
        // From "Mail" (row 3): the next "s" is Spotlight, then it wraps to Safari and sshd.
        #expect(press("sss", in: table, from: 3, typeSelect: &typeSelect) == ["Spotlight", "Safari", "sshd"])
    }

    @Test func withoutSelectionStartsAtTop() {
        var typeSelect = TypeSelect()
        #expect(press("f", in: rows(["Safari", "Finder", "fseventsd"]), typeSelect: &typeSelect) == ["Finder"])
    }

    @Test func repeatedKeyVisitsEveryMatchThenStartsAnotherLap() {
        let table = rows(["a1", "x", "a2", "a3"])
        var typeSelect = TypeSelect()
        #expect(press("aaaa", in: table, typeSelect: &typeSelect) == ["a1", "a2", "a3", "a1"])
    }

    @Test func cyclingReachesEveryProcessWhileRowsReorder() {
        // The table re-sorts between presses (as with % CPU): each press still finds a process
        // that wasn't selected yet in this lap.
        let orders = [["s1", "s2", "s3", "x"], ["s2", "x", "s1", "s3"], ["s3", "s1", "x", "s2"]]
        var typeSelect = TypeSelect()
        var selected: Int?
        var seen: [String] = []
        for (index, names) in orders.enumerated() {
            let table = names.map { (pid: Int32($0.dropFirst()) ?? 0, name: $0) }
            if let current = seen.last { selected = names.firstIndex(of: current) }
            let pick = typeSelect.select("s", at: Double(index * 5), in: table, selected: selected)
            seen.append(pick.map { table[$0].name } ?? "-")
        }
        #expect(Set(seen) == ["s1", "s2", "s3"])
    }

    @Test func quickTypingBuildsAPrefix() {
        let table = rows(["sshd", "Safari Web Content", "Safari", "syslogd"])
        var typeSelect = TypeSelect()
        // "s" goes to the first match; "sa" and "saf" stay on Safari Web Content, which still matches.
        #expect(press("saf", in: table, gap: 0.2, typeSelect: &typeSelect) == ["sshd", "Safari Web Content", "Safari Web Content"])
        // "safari " plus "w": the space continues the name.
        var other = TypeSelect()
        #expect(press("safari w", in: table, gap: 0.2, typeSelect: &other).last == "Safari Web Content")
    }

    @Test func pauseStartsANewSearch() {
        let table = rows(["sshd", "Safari", "Mail"])
        var typeSelect = TypeSelect()
        // Two seconds apart, "s" then "m" are two searches, not the prefix "sm".
        #expect(press("sm", in: table, gap: 2, typeSelect: &typeSelect) == ["sshd", "Mail"])
    }

    @Test func noMatchLeavesSelectionAlone() {
        var typeSelect = TypeSelect()
        #expect(press("z", in: rows(["Safari", "Mail"]), from: 1, typeSelect: &typeSelect) == [nil])
        var prefix = TypeSelect()
        #expect(press("sz", in: rows(["Safari", "Mail"]), gap: 0.2, typeSelect: &prefix) == ["Safari", nil])
    }

    @Test func leadingSpaceDoesNothing() {
        var typeSelect = TypeSelect()
        #expect(press(" ", in: rows(["Safari"]), typeSelect: &typeSelect) == [nil])
    }

    @Test func ignoresCaseAndDiacritics() {
        var typeSelect = TypeSelect()
        #expect(press("Se", in: rows(["Mail", "safari", "École"]), typeSelect: &typeSelect) == ["safari", "École"])
    }

    @Test func otherSelectionStartsANewLapFromThere() {
        let table = rows(["s1", "s2", "s3", "s4"])
        var typeSelect = TypeSelect()
        #expect(typeSelect.select("s", at: 0, in: table, selected: nil) == 0)
        #expect(typeSelect.select("s", at: 5, in: table, selected: 0) == 1)
        // The user clicks s3 (row 2); the next press continues below it, not from the old lap.
        #expect(typeSelect.select("s", at: 10, in: table, selected: 2) == 3)
        #expect(typeSelect.select("s", at: 15, in: table, selected: 3) == 0)
    }
}
