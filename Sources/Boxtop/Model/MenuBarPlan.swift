import Foundation

/// An icon in the menu bar, as the window server lists it.
struct MenuBarIcon: Equatable, Sendable {
    /// Its window, which stays the same when the icon moves or changes its width.
    var id: Int
    /// The process that owns the window.
    var owner = 0
    var x: CGFloat
    var width: CGFloat
    /// The y of its upper edge, which is the display's.
    var top: CGFloat = 0
    /// False for icons a menu bar manager has pushed off screen, and for those macOS drops because
    /// they don't fit.
    var isDrawn: Bool
    /// The widget, if the icon is one of Boxtop's.
    var widget: MenuBarWidget?

    var right: CGFloat { x + width }

    /// The menu bar that `widgets` are in, from right to left.
    ///
    /// On macOS 26 every icon's window belongs to Control Center, so widgets are matched by place, and
    /// windows of other processes aren't icons. macOS lays icons out side by side, drawn or not. Going
    /// from each one to the next leaves out the rest. Every display has a menu bar of its own.
    static func bar(with widgets: [MenuBarWidget: CGRect], among windows: [MenuBarIcon], displays: [CGRect]) -> [MenuBarIcon] {
        var icons = windows.filter(\.isDrawn) + windows.filter { !$0.isDrawn }
        icons.removeAll { icon in
            // Ice colors the menu bar with a window as wide as the display.
            icon.width <= 0 || displays.contains { abs($0.minX - icon.x) <= 1 && abs($0.width - icon.width) <= 1 }
        }
        for index in icons.indices {
            let icon = icons[index]
            icons[index].widget = widgets.first {
                abs($0.value.minX - icon.x) <= 1 && abs($0.value.width - icon.width) <= 1 && abs($0.value.maxY - icon.top) <= 1
            }?.key
        }
        guard let start = icons.first(where: { $0.widget != nil }) else { return [] }
        let hasOneOwner = start.owner != Int(getpid())
        icons.removeAll { abs($0.top - start.top) > 1 || hasOneOwner && $0.owner != start.owner }
        var bar = [start]
        // To the point: the divider of an open section is only 1 pt wide.
        while let next = icons.first(where: { $0.x > bar[0].x && abs($0.x - bar[0].right) < 0.5 }) {
            bar.insert(next, at: 0)
        }
        while let next = icons.first(where: { $0.x < bar[bar.count - 1].x && abs($0.right - bar[bar.count - 1].x) < 0.5 }) {
            bar.append(next)
        }
        return bar
    }
}

/// A display with a menu bar.
struct MenuBarDisplay: Equatable, Sendable {
    var frame: CGRect
    /// The right end of its camera notch.
    var notch: CGFloat?

    /// How wide Boxtop lets the icons get. Without a notch, they share the menu bar with the app's
    /// menus, so they get the right half.
    var room: CGFloat { frame.maxX - (notch.map { $0 + MenuBarPlan.notchMargin } ?? frame.midX) }

    /// Whether an icon that's drawn is on this display. With a notch, icons start 2 pt beyond its edge.
    func shows(_ icon: MenuBarIcon) -> Bool {
        frame.minX - 2 <= icon.x && icon.right <= frame.maxX + 2 && abs(frame.maxY - icon.top) <= 2
    }
}

/// Who put a widget where it is, while a menu bar manager hides icons. A widget without a place is
/// in view where the user put it, and stays there.
enum MenuBarPlace: String, Sendable {
    /// Out of view until there's room.
    case waiting
    /// Boxtop put it in view, beside another widget.
    case placed
    /// The user moved it out of view.
    case putAway
}

/// Why a widget that's on isn't drawn.
enum MenuBarAbsence: Sendable {
    /// The icons in view leave no room for it.
    case noRoom
    /// The user moved it out of view.
    case putAway
    /// Something else, like a menu bar manager that hides all widgets.
    case hidden
}

/// What one look at the menu bar leaves for the next one.
struct MenuBarView: Equatable, Sendable {
    /// The wide icons that push others off screen. A manager has one for each section it hides.
    var dividers: Set<Int> = []

    // As it was when no hidden section was open:
    /// The icons that were drawn, from right to left.
    var drawn: [Int] = []
    /// Whether others were hidden.
    var hidesIcons = false
    /// The widgets' positions, after Boxtop's own moves.
    var positions: [MenuBarWidget: Double] = [:]
}

/// What to do about widgets that a menu bar manager hides.
///
/// Managers such as Ice push icons off screen with a very wide one, the divider. macOS adds new
/// icons left of all others, so new widgets land behind it. Boxtop moves them beside a widget that's
/// in view as long as there's room, those higher in the list first. When the icons in view stop
/// fitting, macOS drops some, and not only Boxtop's, so Boxtop takes widgets back.
struct MenuBarPlan: Equatable, Sendable {
    /// Positions to give widgets, as macOS saves them: a larger one is further left.
    private(set) var moves: [MenuBarWidget: Double] = [:]
    /// Where the widgets are after that.
    private(set) var places: [MenuBarWidget: MenuBarPlace]
    /// Whether widgets are taken back because the icons in view don't fit.
    private(set) var makesRoom = false
    /// For the next plan.
    private(set) var seen: MenuBarView
    private var undrawn: Set<MenuBarWidget>
    private var crowded: Set<MenuBarWidget> = []

    /// The widgets that aren't drawn.
    var missing: [MenuBarWidget: MenuBarAbsence] {
        undrawn.reduce(into: [:]) { missing, widget in
            missing[widget] = crowded.contains(widget) ? .noRoom : places[widget] == .putAway ? .putAway : .hidden
        }
    }

    /// The distance to the neighbor. macOS sorts icons by position, and gives moved ones whole
    /// numbers, so this keeps other icons and the divider from coming in between.
    static let step = 1.0 / 64
    /// How far from the camera notch Boxtop places widgets. macOS drops icons that come too close:
    /// at 25 pt they were still drawn, at 16 pt they weren't.
    static let notchMargin: CGFloat = 25 + slack
    /// How far into that margin the icons may reach after Boxtop has made way, and at most on a
    /// display with less room. Where the widgets are, it only makes way when macOS drops an icon.
    /// Other icons' widths vary: one went from 64 to 71 pt and back.
    static let slack: CGFloat = 7
    /// The position of a widget that's taken back: left of everything, in list order.
    static func away(_ widget: MenuBarWidget) -> Double { 100_000 + Double(widget.order) }

    /// - Parameters:
    ///   - shown: the widgets that are on.
    ///   - bar: the menu bar they're in, from right to left (`MenuBarIcon.bar`).
    ///   - display: the display it's on.
    ///   - room: how wide the icons may get. If every display has a menu bar, all of them show the
    ///     same icons, so that's up to the one with the least room (`MenuBarDisplay.room`).
    ///   - places: from the plan before.
    ///   - saved: the positions macOS has for the widgets.
    ///   - kept: the positions of widgets that are off.
    ///   - last: from the plan before (`seen`).
    ///   - mayPlace: false while Boxtop puts no widgets in view.
    init(for shown: Set<MenuBarWidget>, in bar: [MenuBarIcon], on display: MenuBarDisplay, room: CGFloat,
         places: [MenuBarWidget: MenuBarPlace], saved: [MenuBarWidget: Double], kept: [MenuBarWidget: Double],
         last: MenuBarView, mayPlace: Bool) {
        self.places = places
        seen = last
        undrawn = shown.subtracting(bar.filter(\.isDrawn).compactMap(\.widget))
        guard let first = bar.first else { return }

        let isWide = { (icon: MenuBarIcon) in icon.width >= min(display.frame.width, 4_000) }
        let divider = bar.firstIndex(where: isWide)
        let view = bar[..<(divider ?? bar.count)], behind = bar[(divider ?? bar.count)...]
        // When a manager shows a section, its divider is still there, but narrow: 1 pt with Ice.
        let narrow = bar.filter { !isWide($0) && last.dividers.contains($0.id) } + view.filter { $0.width <= 1 }
        let isOpen = !narrow.isEmpty
        seen.dividers = Set((bar.filter(isWide) + narrow).map(\.id))

        // From right to left, the first icon is the clock, so it's in view. In a mirrored menu bar the
        // first ones are those a manager hides. Boxtop leaves the widgets alone there.
        let isClosed = !isOpen && divider.map { $0 > 0 && first.isDrawn } ?? true
        if isClosed {
            seen.drawn = view.filter(\.isDrawn).map(\.id)
            seen.hidesIcons = !behind.isEmpty
            seen.positions = saved
            noteMovesByUser(view: view, behind: behind, saved: saved, last: last)
        }
        guard isClosed, !behind.isEmpty else {
            // Nothing hides widgets now. Those that don't fit still have a place on the screen.
            crowded = Set(bar.filter { !$0.isDrawn && display.frame.minX <= $0.x && $0.x < display.frame.maxX }.compactMap(\.widget))
            // A second section may still be hidden. What waits there has no room beside those in view.
            if isOpen, undrawn != shown { crowded.formUnion(undrawn.filter { self.places[$0] == .waiting }) }
            return
        }
        makeOrUseRoom(view: view, behind: behind, limit: display.frame.maxX - room, isLessElsewhere: room < display.room,
                      saved: saved, kept: kept, mayPlace: mayPlace)
        // So that the next look doesn't mix up what the user moves with what Boxtop has moved.
        seen.positions.merge(moves) { $1 }
    }

    /// Finds out which widgets the user moved since the last look, by the icons around them.
    ///
    /// Their positions say less: at the end of a ⌘-drag macOS gives every icon a new one. A widget
    /// that was dragged can get its old one again, but hardly all of them do.
    private mutating func noteMovesByUser(view: ArraySlice<MenuBarIcon>, behind: ArraySlice<MenuBarIcon>,
                                          saved: [MenuBarWidget: Double], last: MenuBarView) {
        let hasNewPositions = saved.contains { $0.value != last.positions[$0.key, default: $0.value] }
        let mayBeDragged = { hasNewPositions || saved[$0] != last.positions[$0] }
        for icon in behind {
            guard let widget = icon.widget, places[widget] != .waiting, places[widget] != .putAway else { continue }
            let wasInView = last.hidesIcons && last.drawn.contains(icon.id)
            // Icons that were left of it are still in view. If the divider had moved, it would hide those too.
            let hasPassedOthers = last.drawn.drop { $0 != icon.id }.contains { id in view.contains { $0.id == id } }
            // Otherwise it's new, or something else brought it here: the manager started, or moved its divider.
            places[widget] = wasInView && (hasPassedOthers || mayBeDragged(widget)) ? .putAway : .waiting
        }
        for icon in view {
            guard let widget = icon.widget, let place = places[widget] else { continue }
            switch place {
            case .putAway:
                if !behind.isEmpty { places[widget] = nil }
            case .waiting where !behind.isEmpty && saved[widget] != Self.away(widget):
                // Without a drag it wasn't the user: macOS took its time, or the divider moved.
                places[widget] = mayBeDragged(widget) ? nil : .placed
            default:
                if mayHaveMoved(icon, since: last) { places[widget] = nil }
            }
        }
    }

    /// Whether an icon that's drawn, and was before, isn't in the same place among the others: they
    /// have changed less without it. When neighbors change places, that's true for both.
    private func mayHaveMoved(_ icon: MenuBarIcon, since last: MenuBarView) -> Bool {
        guard last.drawn.contains(icon.id), seen.drawn.contains(icon.id) else { return false }
        let changes = seen.drawn.difference(from: last.drawn).count
        return seen.drawn.filter { $0 != icon.id }.difference(from: last.drawn.filter { $0 != icon.id }).count < changes
    }

    /// Takes widgets back if the icons in view don't fit, and otherwise puts waiting ones in view.
    /// `limit` is how far left they may get, and `isLessElsewhere` whether that's due to another display.
    private mutating func makeOrUseRoom(view: ArraySlice<MenuBarIcon>, behind: ArraySlice<MenuBarIcon>, limit: CGFloat, isLessElsewhere: Bool,
                                        saved: [MenuBarWidget: Double], kept: [MenuBarWidget: Double], mayPlace: Bool) {
        guard let leftmost = view.last else { return }
        let inView = Set(view.compactMap(\.widget))
        let widths = Dictionary((view + behind).compactMap { icon in icon.widget.map { ($0, icon.width) } }) { first, _ in first }

        // Icons that don't fit end up left of those that do. They aren't always the last ones added.
        // What isn't drawn on another display can't be told from here, so there the width has to do.
        var excess = limit - Self.slack - leftmost.x
        guard leftmost.isDrawn, !isLessElsewhere || excess <= 0 else {
            // The menus of the app in front may leave less room than that. Then one widget goes at a time.
            excess = max(excess, 1)
            for widget in inView where places[widget] == .waiting { excess -= widths[widget] ?? 0 }
            var leaving = MenuBarWidget.allCases.reversed().filter { inView.contains($0) && places[$0] == .placed }
            // One always stays, for the others to go beside.
            if !inView.contains(where: { places[$0] == nil }) { leaving = leaving.dropLast() }
            for widget in leaving where excess > 0 {
                takeBack(widget)
                makesRoom = true
                excess -= widths[widget] ?? 0
            }
            crowded = Set(undrawn.filter { places[$0] == .waiting || inView.contains($0) })
            return
        }

        var positions = saved.filter { inView.contains($0.key) && places[$0.key] != .waiting }
        // With none in view, the place of one that's off is as good. The rightmost is the most
        // likely to be in view.
        if positions.isEmpty, let rightmost = kept.min(by: { ($0.value, $0.key.order) < ($1.value, $1.key.order) }) {
            positions = [rightmost.key: rightmost.value]
        }
        let list = MenuBarWidget.allCases, waiting = Set(behind.compactMap(\.widget)).filter { places[$0] == .waiting }
        var room = leftmost.x - limit
        for (index, widget) in list.enumerated() where waiting.contains(widget) {
            guard let width = widths[widget], let position = Self.position(for: index, among: positions, kept: kept) else { continue }
            if position == saved[widget] {
                // On its way there, or macOS doesn't go by the position. Trying again wouldn't help.
                positions[widget] = position
                continue
            }
            // Widgets Boxtop placed further down the list make way.
            var freed = room, leaving: [MenuBarWidget] = []
            for later in list[(index + 1)...].reversed() where freed < width && inView.contains(later) && places[later] == .placed {
                freed += widths[later] ?? 0
                leaving.append(later)
            }
            guard mayPlace, width <= freed else {
                crowded.insert(widget)
                continue
            }
            for later in leaving {
                takeBack(later)
                positions[later] = nil
                crowded.insert(later)
            }
            room = freed - width
            positions[widget] = position
            moves[widget] = position
            places[widget] = .placed
            undrawn.remove(widget)
        }
    }

    /// The position just left of all widgets before the one at `index` in the list, or if there are
    /// none, just right of those after it. Widgets that are off come back to the positions in `kept`,
    /// so it stays on this side of those.
    private static func position(for index: Int, among positions: [MenuBarWidget: Double], kept: [MenuBarWidget: Double]) -> Double? {
        let taken = Array(positions.values) + Array(kept.values)
        if let right = MenuBarWidget.allCases[..<index].compactMap({ positions[$0] }).max() {
            let next = taken.filter { $0 > right }.min() ?? .infinity
            return right + min(step, (next - right) / 2)
        }
        guard let left = positions.values.min() else { return nil }
        let next = taken.filter { $0 < left }.max() ?? 0
        return left - min(step, (left - next) / 2)
    }

    private mutating func takeBack(_ widget: MenuBarWidget) {
        moves[widget] = Self.away(widget)
        places[widget] = .waiting
        undrawn.insert(widget)
    }
}

/// What the defaults keep about the widgets' places in the menu bar: the positions macOS saves for
/// status items, and what Boxtop adds to them.
struct MenuBarPlaces {
    var defaults = UserDefaults.standard

    static func autosaveName(_ widget: MenuBarWidget) -> String { "Boxtop.\(widget.rawValue)" }

    /// Where macOS saves an item's position. Not documented: if a future macOS renames it, widgets
    /// lose their place when they're turned off, and new ones stay wherever macOS puts them.
    static func positionKey(_ widget: MenuBarWidget) -> String { "NSStatusItem Preferred Position " + autosaveName(widget) }

    func position(of widget: MenuBarWidget) -> Double? { Self.position(defaults.object(forKey: Self.positionKey(widget))) }

    func setPosition(_ position: Double?, of widget: MenuBarWidget) {
        let key = Self.positionKey(widget)
        if let position { defaults.set(position, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// Text on macOS 27, reportedly.
    private static func position(_ saved: Any?) -> Double? {
        guard let position = (saved as? NSNumber)?.doubleValue ?? (saved as? String).flatMap(Double.init),
              position.isFinite else { return nil }
        return position
    }

    /// Who put the widgets where they are (`MenuBarPlan.places`).
    var current: [MenuBarWidget: MenuBarPlace] {
        get { read("menuBarPlaces") { ($0 as? String).flatMap(MenuBarPlace.init) } }
        nonmutating set { write(newValue.mapValues(\.rawValue), "menuBarPlaces") }
    }

    /// Positions the user gave widgets that are off now. Removing a status item erases its position.
    private(set) var kept: [MenuBarWidget: Double] {
        get { read("menuBarPositions", Self.position) }
        nonmutating set { write(newValue, "menuBarPositions") }
    }

    /// Whether a widget stays where it is when one before it in the list is turned on. The others
    /// go in again, left of that one. Where Boxtop put a widget means nothing without a manager.
    /// `last` is what the last look at the menu bar left (`MenuBarPlan.seen`).
    func stays(_ widget: MenuBarWidget, last: MenuBarView) -> Bool {
        guard let position = position(of: widget) else { return false }
        // The user may have moved it since that look: a ⌘-drag changes every position.
        let mayBeMoved = position != last.positions[widget]
        return switch current[widget] {
        case nil, .putAway: true
        case .placed: mayBeMoved || !last.dividers.isEmpty
        case .waiting: mayBeMoved
        }
    }

    /// Call before the widget's status item is created: macOS reads its position then.
    func willAdd(_ widget: MenuBarWidget) {
        if let position = kept[widget] {
            kept[widget] = nil
            setPosition(position, of: widget)
        }
        // Without one it goes left of everything. An old one could be in view by now.
        if current[widget] == .waiting { setPosition(nil, of: widget) }
    }

    /// Call before the widget's status item is removed. Only a place in view that the user chose is
    /// kept. Otherwise Boxtop finds the widget a new one when it's back. That goes for one the user
    /// has just moved, too: its position may as well be new, and hidden, because another icon was dragged.
    func willRemove(_ widget: MenuBarWidget, last: MenuBarView) {
        let isInView = switch current[widget] {
        case nil: true
        case .placed, .waiting: false
        // Without a manager, nothing is out of view.
        case .putAway: last.dividers.isEmpty
        }
        if isInView, let position = position(of: widget) { kept[widget] = position }
        current[widget] = nil
        setPosition(nil, of: widget)
    }

    private func read<Value>(_ key: String, _ value: (Any) -> Value?) -> [MenuBarWidget: Value] {
        (defaults.dictionary(forKey: key) ?? [:]).reduce(into: [:]) { values, entry in
            if let widget = MenuBarWidget(rawValue: entry.key) { values[widget] = value(entry.value) }
        }
    }

    private func write(_ values: [MenuBarWidget: some Any], _ key: String) {
        let stored = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        if stored.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(stored, forKey: key) }
    }
}
