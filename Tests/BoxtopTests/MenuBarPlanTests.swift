import Foundation
import Testing
@testable import Boxtop

/// A Mac with Ice, whose menu bar behaves like the one of macOS 26.7.3:
/// - Icons sit side by side from the right edge, sorted by saved position. Those without one go
///   left of all others, in the order they were added.
/// - Icons that don't fit aren't drawn, and go on left of those that do. The menus of the app in
///   front can leave them less room.
/// - Ice's divider is 5016 pt wide and pushes everything left of it off screen. It's 1 pt wide
///   while Ice shows the hidden section, which it also does during a ⌘-drag.
/// - A ⌘-drag gives every icon a new position: the width of all icons right of it.
///
/// Most of this was measured. What a ⌘-drag does is from macOS's machine code, and that long menus
/// take room from the icons is an assumption.
private final class FakeMac {
    static let display = MenuBarDisplay(frame: CGRect(x: 0, y: 0, width: 2056, height: 1329), notch: 1138)
    static let full: [MenuBarWidget: CGFloat] = [.cpu: 98, .gpu: 98, .memory: 99, .disk: 101, .network: 118, .power: 105, .temperature: 98]
    static let glyphs: [MenuBarWidget: CGFloat] = [.cpu: 32, .gpu: 32, .memory: 33, .disk: 35, .network: 32, .power: 39, .temperature: 27]

    enum Name: Hashable {
        case widget(MenuBarWidget), app(String), ice, divider, alwaysHiddenDivider
        var isDivider: Bool { self == .divider || self == .alwaysHiddenDivider }
        var widget: MenuBarWidget? { if case let .widget(widget) = self { widget } else { nil } }
    }
    struct Icon { var id: Int; var name: Name; var position: Double?; var width: CGFloat }

    let places = MenuBarPlaces(defaults: MemoryDefaults())
    /// In the order they were added.
    private(set) var icons: [Icon] = []
    private var lastID = 0
    private var widths = FakeMac.full
    /// Ice's own icons while it isn't running.
    private var iceIcons: [Icon] = []
    /// Boxtop's widgets while it isn't running.
    private var closedWidgets: Set<MenuBarWidget>?
    /// Ice shows its hidden section.
    var isOpen = false
    /// The divider's width then.
    var openWidth: CGFloat = 1
    /// How far the menus of the app in front reach beyond the notch.
    var menus: CGFloat = 0
    /// Whether macOS moves an icon when its position is set.
    var goesByPosition = true

    /// Widgets in view that the user moved there. Boxtop mustn't move them.
    private(set) var movedByUser: Set<MenuBarWidget> = []
    /// Widgets the user moved into the hidden section.
    private(set) var putAwayByUser: Set<MenuBarWidget> = []

    private(set) var drags = 0
    /// Whether the user has dragged something since Boxtop last saw the bar with the hidden section closed.
    private(set) var hasUnseenDrag = false

    private var seen = MenuBarView()
    private(set) var isPaused = false

    init(hasIce: Bool = true, alwaysHides: Bool = false) {
        // The clock and eleven more icons, 550 pt in all, then Ice's own, its divider and hidden icons.
        for (index, width) in [124, 42, 31, 32, 64, 38, 32, 44, 38, 36, 32, 37].enumerated() {
            add(.app("visible \(index)"), position: Double(index * 45) + 0.5, width: CGFloat(width))
        }
        guard hasIce else { return }
        add(.ice, position: 674, width: 33)
        add(.divider, position: 707, width: 5016)
        for (index, width) in [33, 32, 47, 40].enumerated() {
            add(.app("hidden \(index)"), position: 5723 + Double(index * 40), width: CGFloat(width))
        }
        if alwaysHides { showAlwaysHiddenSection(true) }
    }

    private func add(_ name: Name, position: Double?, width: CGFloat) {
        lastID += 1
        icons.append(Icon(id: lastID, name: name, position: position, width: width))
    }

    // MARK: macOS

    /// By position.
    private func icons(isOpen: Bool) -> [Icon] {
        icons.enumerated().sorted {
            ($0.element.position ?? .infinity, $0.offset) < ($1.element.position ?? .infinity, $1.offset)
        }.map { entry in
            var icon = entry.element
            if isOpen, icon.name == .divider { icon.width = openWidth }
            return icon
        }
    }

    /// Goes through the icons from the right. When one doesn't fit, others are dropped until it does,
    /// from the left. One that wouldn't fit even alone is dropped, with all that come after it.
    private func dropped(_ widths: [CGFloat]) -> Set<Int> {
        let space = Self.display.frame.maxX + 2 - Self.display.notch! - max(20, menus)
        var used: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if used + width <= space {
                used += width
                continue
            }
            guard width <= space else { return Set(index..<widths.count) }
            var end = index
            while used + width > space {
                end -= 1
                used -= widths[end]
            }
            return Set(end..<index).union(index + 1..<widths.count)
        }
        return []
    }

    /// All icons as they're laid out, from right to left.
    func layout(isOpen: Bool? = nil) -> [(name: Name, icon: MenuBarIcon)] {
        let sorted = icons(isOpen: isOpen ?? self.isOpen), dropped = dropped(sorted.map(\.width))
        let order = sorted.indices.filter { !dropped.contains($0) } + sorted.indices.filter(dropped.contains)
        var x = Self.display.frame.maxX + 2
        return order.map { index in
            let icon = sorted[index]
            x -= icon.width
            return (icon.name, MenuBarIcon(id: icon.id, owner: 1, x: x, width: icon.width, top: Self.display.frame.maxY, isDrawn: !dropped.contains(index)))
        }
    }

    /// The names of the icons that no divider hides once the hidden section is closed, by position.
    private var inFront: [Name] { Array(icons(isOpen: false).prefix { $0.width < 2_000 }.map(\.name)) }

    var hasManager: Bool { icons.contains { $0.name == .divider } }
    var on: Set<MenuBarWidget> { Set(icons.compactMap(\.name.widget)) }
    /// The widgets that are drawn, from right to left.
    var inView: [MenuBarWidget] { layout().filter(\.icon.isDrawn).compactMap(\.name.widget) }
    /// Icons that no divider hides and that aren't drawn, because they don't fit.
    private var missing: [Name] { inFront.filter(Set(layout().filter { !$0.icon.isDrawn }.map(\.name)).contains) }
    var isFull: Bool { !missing.isEmpty }
    /// The ones of other apps.
    var missingApps: [Name] { missing.filter { $0.widget == nil } }

    /// macOS has moved the icons to the positions set in the meantime.
    func catchUp() {
        goesByPosition = true
        for index in icons.indices { if let widget = icons[index].name.widget { icons[index].position = places.position(of: widget) } }
    }

    private func setPosition(_ position: Double?, of name: Name) {
        guard let index = icons.firstIndex(where: { $0.name == name }) else { return }
        icons[index].position = position
        if let widget = name.widget { places.setPosition(position, of: widget) }
    }

    // MARK: The user and other apps

    /// ⌘-drags an icon right of the one called `neighbor`, or left of it.
    func drag(_ name: Name, _ side: Side, of neighbor: Name) {
        guard name != neighbor, icons.contains(where: { $0.name == name }), icons.contains(where: { $0.name == neighbor }) else { return }
        let before = inFront, wasFull = isFull
        var order = icons(isOpen: true)
        let icon = order.remove(at: order.firstIndex { $0.name == name }!)
        let index = order.firstIndex { $0.name == neighbor }!
        order.insert(icon, at: side == .right ? index : index + 1)
        var total = 0.0
        for icon in order {
            // macOS doesn't save 0.
            setPosition(total > 0 ? total : 0.5, of: icon.name)
            total += icon.width
        }
        drags += 1
        hasUnseenDrag = true
        if let widget = name.widget { noteMove(of: widget, from: before, wasFull: wasFull) }
    }
    enum Side { case left, right }

    /// Whose a widget is after it was dragged. Boxtop can only tell when it has seen the widget where
    /// it was before, with the hidden section closed.
    private func noteMove(of widget: MenuBarWidget, from before: [Name], wasFull: Bool) {
        let after = inFront, name = Name.widget(widget)
        let wasSeen = icons.contains { $0.name == name && seen.drawn.contains($0.id) }
        if !after.contains(name) {
            if before.contains(name), wasSeen, seen.hidesIcons { putAwayByUser.insert(widget) }
            movedByUser.remove(widget)
        } else if !before.contains(name) {
            putAwayByUser.remove(widget)
            if places.current[widget] != .placed { movedByUser.insert(widget) }
        } else if before != after, wasSeen, !isOpen, !wasFull, !isFull {
            // Otherwise icons that aren't drawn, or won't be when the section is closed, may have been
            // between the old place and the new one.
            movedByUser.insert(widget)
        }
    }

    /// Whether macOS sorts the divider between a widget and what Boxtop puts beside it. Their numbers
    /// can be the same after a drag while Ice or Boxtop wasn't running.
    var dividerIsTooClose: Bool {
        guard let divider = icons.first(where: { $0.name == .divider })?.position else { return false }
        return icons.contains { $0.name.widget != nil && abs(($0.position ?? .infinity) - divider) < 0.25 }
    }
    func moveDividerAway() {
        while dividerIsTooClose, let index = icons.firstIndex(where: { $0.name == .divider }) { icons[index].position! += 0.5 }
        noteNewOrder()
    }
    func moveDivider(to position: Double) {
        icons[icons.firstIndex { $0.name == .divider }!].position = position
        noteNewOrder()
    }

    /// After something else than the user has changed the order: what counts as the user's doing.
    private func noteNewOrder() {
        guard hasManager else { return }
        let isInFront = Set(inFront.compactMap(\.widget))
        movedByUser.formIntersection(isInFront)
        putAwayByUser.subtract(isInFront)
    }

    func addApp(_ name: String, width: CGFloat, position: Double?) {
        guard !icons.contains(where: { $0.name == .app(name) }) else { return }
        add(.app(name), position: position, width: width)
    }
    func quitApp(_ name: String) { icons.removeAll { $0.name == .app(name) } }
    func resizeApp(_ name: String, to width: CGFloat) {
        if let index = icons.firstIndex(where: { $0.name == .app(name) }) { icons[index].width = width }
    }

    func quitIce() {
        iceIcons = icons.filter { $0.name == .ice || $0.name.isDivider }
        icons.removeAll { $0.name == .ice || $0.name.isDivider }
        isOpen = false
    }

    /// Its icons are new, but have the positions they had.
    func startIce() {
        for icon in iceIcons { add(icon.name, position: icon.position, width: icon.width) }
        iceIcons = []
        noteNewOrder()
    }

    /// Ice's section for icons that stay hidden when it shows the others for a moment.
    func showAlwaysHiddenSection(_ shows: Bool) {
        icons.removeAll { $0.name == .alwaysHiddenDivider }
        if shows, hasManager { add(.alwaysHiddenDivider, position: 100_000_000, width: 5016) }
    }

    // MARK: Boxtop

    /// What MenuBarController does when the settings change.
    func show(_ shown: Set<MenuBarWidget>, _ widths: [MenuBarWidget: CGFloat] = [:]) {
        self.widths.merge(widths) { $1 }
        on.subtracting(shown).forEach(remove)
        let left = on.intersection(shown)
        let placed = MenuBarWidget.placement(shown: shown, inMenuBar: left, staying: left.filter { places.stays($0, last: seen) })
        let again = left.intersection(placed)
        #expect(again.isDisjoint(with: movedByUser.union(putAwayByUser)), "took \(again) out, moved by the user: \(movedByUser), put away: \(putAwayByUser)")
        again.forEach(remove)
        placed.forEach(add)
        for index in icons.indices { if let widget = icons[index].name.widget { icons[index].width = self.widths[widget]! } }
        isPaused = false
    }

    private func add(_ widget: MenuBarWidget) {
        places.willAdd(widget)
        add(.widget(widget), position: places.position(of: widget), width: widths[widget]!)
    }

    private func remove(_ widget: MenuBarWidget) {
        places.willRemove(widget, last: seen)
        icons.removeAll { $0.name == .widget(widget) }
        movedByUser.remove(widget)
        putAwayByUser.remove(widget)
    }

    func quitBoxtop() {
        closedWidgets = on
        icons.removeAll { $0.name.widget != nil }
        seen = MenuBarView()
        isPaused = false
    }

    func startBoxtop() {
        guard let widgets = closedWidgets else { return }
        MenuBarWidget.allCases.filter(widgets.contains).forEach(add)
        closedWidgets = nil
        noteNewOrder()
    }

    func endPause() { isPaused = false }

    func plan() -> MenuBarPlan {
        let bar = layout(), frame = Self.display.frame
        let frames = bar.reduce(into: [MenuBarWidget: CGRect]()) { frames, entry in
            if let widget = entry.name.widget { frames[widget] = CGRect(x: entry.icon.x, y: frame.maxY - 39, width: entry.icon.width, height: 39) }
        }
        // The window that Ice colors the menu bar with, an app's own, and icons on a display below this one.
        let others = [MenuBarIcon(id: -1, owner: 2, x: 0, width: frame.width, top: frame.maxY, isDrawn: true),
                      MenuBarIcon(id: -2, owner: 3, x: 718, width: 620, top: frame.maxY, isDrawn: true)]
            + bar.map { MenuBarIcon(id: -10 - $0.icon.id, owner: 1, x: $0.icon.x, width: $0.icon.width, top: 0, isDrawn: true) }
        return MenuBarPlan(for: on, in: MenuBarIcon.bar(with: frames, among: others + bar.map(\.icon).reversed(), displays: [frame]),
                           on: Self.display, room: Self.display.room, places: places.current,
                           saved: on.reduce(into: [:]) { $0[$1] = places.position(of: $1) }, kept: places.kept, last: seen, mayPlace: !isPaused)
    }

    /// One look at the menu bar, as MenuBarController does it.
    @discardableResult func look(_ comment: String = "", sourceLocation: SourceLocation = #_sourceLocation) -> (plan: MenuBarPlan, isDone: Bool) {
        let plan = plan()
        let isDone = plan.moves.isEmpty && seen == plan.seen && places.current == plan.places
        seen = plan.seen
        places.current = plan.places
        if !isOpen { hasUnseenDrag = false }
        if plan.makesRoom { isPaused = true }
        let others = inView.filter { plan.moves[$0] == nil }.compactMap(places.position)
        #expect(Set(others + plan.moves.values).count == Set(others).count + plan.moves.count, "same position twice. \(comment)", sourceLocation: sourceLocation)
        for (widget, position) in plan.moves {
            #expect(!movedByUser.contains(widget) && !putAwayByUser.contains(widget), "moved \(widget), which the user had moved. \(comment)", sourceLocation: sourceLocation)
            // macOS keeps it as a Float.
            if goesByPosition { setPosition(Double(Float(position)), of: .widget(widget)) } else { places.setPosition(position, of: widget) }
        }
        if goesByPosition, plan.moves.keys.contains(where: { plan.places[$0] == .placed }) {
            let end = layout().prefix { $0.icon.width < 2_000 }.map(\.icon.x).min() ?? 0
            #expect(end >= Self.display.frame.maxX - Self.display.room, "too close to the notch: \(end). \(comment)", sourceLocation: sourceLocation)
        }
        return (plan, isDone)
    }

    /// Looks until there's nothing left to do.
    @discardableResult func settle(_ comment: String = "", sourceLocation: SourceLocation = #_sourceLocation) -> MenuBarPlan {
        for _ in 0..<12 {
            let (plan, isDone) = look(comment, sourceLocation: sourceLocation)
            if isDone { return plan }
        }
        Issue.record("still moving widgets after 12 looks. \(comment)", sourceLocation: sourceLocation)
        return plan()
    }
}

/// Repeatable random numbers.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private extension MenuBarPlan {
    var noRoom: Set<MenuBarWidget> { Set(missing.filter { $0.value == .noRoom }.keys) }
    var hidden: Set<MenuBarWidget> { Set(missing.filter { $0.value == .hidden }.keys) }
    var putAway: Set<MenuBarWidget> { Set(missing.filter { $0.value == .putAway }.keys) }
}

@Suite struct MenuBarPlanTests {
    private let all = Set(MenuBarWidget.allCases)

    /// The Mac this was measured on: the user had moved CPU into view, and turns on the rest.
    private func mac(_ shown: Set<MenuBarWidget> = Set(MenuBarWidget.allCases), _ widths: [MenuBarWidget: CGFloat] = FakeMac.full,
                     alwaysHides: Bool = false) -> FakeMac {
        let mac = FakeMac(alwaysHides: alwaysHides)
        mac.show([.cpu], widths)
        mac.settle()
        mac.drag(.widget(.cpu), .right, of: .ice)
        mac.settle()
        mac.show(shown)
        return mac
    }

    // MARK: Room

    @Test func newWidgetsGoBesideTheOneInViewWhileThereIsRoom() {
        let mac = mac()
        #expect(mac.inView == [.cpu])
        let plan = mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
        #expect(plan.noRoom == [.disk, .network, .power, .temperature] && plan.missing.count == 4)
        #expect(mac.missingApps.isEmpty)
    }

    @Test func narrowerWidgetsMakeRoomForMore() {
        let mac = mac()
        mac.settle()
        mac.show(all, FakeMac.glyphs)
        #expect(mac.settle().missing.isEmpty)
        #expect(mac.inView == MenuBarWidget.allCases)
        // Back to full size they don't fit, and macOS drops icons until Boxtop takes some back.
        mac.show(all, FakeMac.full)
        #expect(!mac.missingApps.isEmpty)
        #expect(mac.settle().noRoom == [.disk, .network, .power, .temperature])
        #expect(mac.inView == [.cpu, .gpu, .memory])
        #expect(mac.missingApps.isEmpty)
        // They're in list order in the hidden section too.
        #expect(mac.layout().compactMap(\.name.widget) == MenuBarWidget.allCases)
    }

    @Test func widgetsHigherInTheListGetTheRoom() {
        let mac = mac()
        mac.settle()
        mac.show(all.subtracting([.gpu]))
        mac.settle()
        #expect(mac.inView == [.cpu, .memory, .disk])
        mac.show(all)
        #expect(mac.plan().noRoom == [.disk, .network, .power, .temperature])
        #expect(mac.settle().noRoom == [.disk, .network, .power, .temperature])
        #expect(mac.inView == [.cpu, .gpu, .memory])
        // List order for those that wait, too.
        #expect(mac.layout().compactMap(\.name.widget) == MenuBarWidget.allCases)
        mac.quitBoxtop()
        mac.startBoxtop()
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
    }

    @Test func widgetsMakeWayForOtherIcons() {
        let mac = mac()
        mac.settle()
        mac.addApp("call", width: 60, position: 300)
        #expect(!mac.missingApps.isEmpty || mac.inView.count < 3)
        #expect(mac.settle().noRoom.contains(.memory))
        #expect(mac.inView == [.cpu, .gpu])
        #expect(mac.missingApps.isEmpty)
        // Not back at once when it leaves, since it may come and go. A change in Settings or some time will do.
        mac.quitApp("call")
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu])
        mac.endPause()
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
    }

    /// One icon on that Mac changes its width between 64 and 71 pt.
    @Test func anIconThatGrowsAndShrinksChangesNothing() {
        for width in [64.0, 71] {
            let mac = mac()
            mac.resizeApp("visible 4", to: width)
            mac.settle()
            for width in [71.0, 64, 71] {
                mac.resizeApp("visible 4", to: width)
                #expect(mac.settle().moves.isEmpty)
                #expect(mac.inView == [.cpu, .gpu, .memory] && mac.missingApps.isEmpty)
            }
        }
    }

    /// Boxtop doesn't know how much room is left then. So one widget goes at a time, until all icons fit.
    @Test func widgetsMakeWayForLongMenus() {
        for (menus, inView) in [(60, [.cpu, .gpu]), (100, [.cpu, .gpu]), (150, [.cpu])] as [(CGFloat, [MenuBarWidget])] {
            let mac = mac([.cpu, .gpu, .memory])
            mac.settle()
            mac.menus = menus
            #expect(mac.isFull)
            let missing = Set([.cpu, .gpu, .memory]).subtracting(inView)
            #expect(mac.settle().noRoom == missing && mac.inView == inView && mac.missingApps.isEmpty, "\(menus) pt")
            mac.menus = 0
            mac.endPause()
            mac.settle()
            #expect(mac.inView == [.cpu, .gpu, .memory])
        }
    }

    @Test func oneWidgetAlwaysStaysInView() {
        let mac = mac([.cpu, .gpu, .memory])
        mac.settle()
        // All that's left was placed by Boxtop, and no place is kept to go back to.
        mac.show([.gpu, .memory])
        mac.settle()
        mac.show([.cpu, .gpu, .memory])
        mac.settle()
        mac.drag(.widget(.cpu), .left, of: .divider)
        mac.settle()
        #expect(mac.places.current == [.cpu: .putAway, .gpu: .placed, .memory: .placed] && mac.places.kept.isEmpty)
        mac.addApp("call", width: 400, position: 300)
        #expect(mac.settle().noRoom == [.gpu, .memory])
        #expect(mac.places.current[.gpu] == .placed && mac.places.current[.memory] == .waiting)
        mac.quitApp("call")
        mac.endPause()
        mac.settle()
        #expect(mac.inView == [.gpu, .memory])
    }

    /// Widgets are only taken back as far as needed, and the ones on their way out count.
    @Test func noMoreWidgetsLeaveThanNeeded() {
        let mac = mac(all, FakeMac.glyphs)
        mac.settle()
        // 65 pt too wide, and those two have 66.
        mac.addApp("call", width: 147, position: 300)
        mac.goesByPosition = false
        let first = mac.plan()
        #expect(Set(first.moves.keys) == [.temperature, .power])
        mac.settle()
        #expect(mac.plan().moves.isEmpty)
        #expect(mac.places.current.filter { $0.value == .waiting }.count == 2)
    }

    /// Memory makes way for GPU, but macOS hasn't moved it yet when Power is turned on.
    @Test func nothingGoesBesideAWidgetThatLeaves() {
        let mac = mac([.cpu, .memory])
        mac.settle()
        mac.addApp("call", width: 60, position: 300)
        mac.goesByPosition = false
        mac.show([.cpu, .gpu, .memory])
        mac.look()
        mac.show([.cpu, .gpu, .memory, .power], [.power: 39])
        mac.look()
        mac.catchUp()
        #expect(mac.inView == [.cpu, .gpu, .power] && mac.missingApps.isEmpty)
    }

    // MARK: The user's places

    @Test func aDragElsewhereChangesNothingForBoxtop() {
        let mac = mac()
        mac.settle()
        // Every icon gets a new position, also the widgets in the hidden section.
        mac.drag(.app("visible 3"), .left, of: .app("visible 7"))
        #expect(MenuBarWidget.allCases.allSatisfy { mac.places.position(of: $0) != nil })
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
        #expect(mac.places.current == [.gpu: .placed, .memory: .placed, .disk: .waiting, .network: .waiting, .power: .waiting, .temperature: .waiting])
        // They still make way, and new ones still find their place.
        mac.addApp("call", width: 60, position: 300)
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu] && mac.missingApps.isEmpty)
        mac.quitApp("call")
        mac.show(all, FakeMac.glyphs)
        mac.settle()
        #expect(mac.inView == MenuBarWidget.allCases)
    }

    /// Also when the icon goes right between them, and when it's one the hidden section had.
    @Test func widgetsMakeWayForAnIconDraggedIntoView() {
        for hidden in 0..<4 {
            for neighbor in (1..<12).map({ FakeMac.Name.app("visible \($0)") }) + [.widget(.cpu), .widget(.gpu), .widget(.memory), .ice] {
                let mac = mac()
                mac.settle()
                mac.drag(.app("hidden \(hidden)"), .left, of: neighbor)
                mac.settle()
                #expect(mac.inView == [.cpu, .gpu] && mac.missingApps.isEmpty, "\(hidden) left of \(neighbor)")
                #expect(mac.places.current[.memory] == .waiting && mac.places.current[.gpu] == .placed, "\(hidden) left of \(neighbor)")
            }
        }
    }

    @Test func widgetsTheUserMovesStayThere() {
        let mac = mac()
        mac.settle()
        // Next to the clock, out of the hidden section, and into it.
        mac.drag(.widget(.gpu), .left, of: .app("visible 0"))
        mac.settle()
        mac.drag(.widget(.memory), .left, of: .app("hidden 1"))
        let plan = mac.settle()
        #expect(mac.inView == [.gpu, .cpu, .disk])
        #expect(plan.putAway == [.memory] && plan.hidden.isEmpty)
        // CPU and GPU are the user's now, so Disk makes way, and that's all there is.
        mac.addApp("call", width: 250, position: 300)
        mac.settle()
        #expect(mac.places.current[.disk] == .waiting && mac.places.current[.memory] == .putAway)
        #expect(mac.places.current[.cpu] == nil && mac.places.current[.gpu] == nil)
    }

    /// Several drags before Boxtop looks again, or while the hidden section is open.
    @Test func quickMovesAreTheUsersToo() {
        for isOpen in [false, true] {
            let mac = mac(all, FakeMac.glyphs)
            mac.settle()
            let places = mac.places.current
            mac.isOpen = isOpen
            mac.settle()
            mac.drag(.widget(.gpu), .left, of: .app("visible 2"))
            mac.drag(.app("visible 9"), .left, of: .app("visible 4"))
            mac.drag(.widget(.power), .right, of: .app("visible 8"))
            mac.drag(.widget(.disk), .left, of: .app("hidden 0"))
            if isOpen { #expect(mac.settle().places == places) }
            mac.isOpen = false
            mac.settle()
            #expect(mac.places.current == [.memory: .placed, .network: .placed, .temperature: .placed, .disk: .putAway])
        }
    }

    @Test func widgetsTheUserSwapsStayThere() {
        let mac = mac()
        mac.settle()
        mac.drag(.widget(.memory), .right, of: .widget(.gpu))
        mac.settle()
        #expect(mac.inView == [.cpu, .memory, .gpu])
        #expect(mac.places.current[.memory] == nil && mac.places.current[.gpu] == nil)
        mac.addApp("call", width: 60, position: 300)
        mac.settle()
        #expect(mac.places.position(of: .memory)! < mac.places.position(of: .gpu)!)
    }

    /// GPU was as wide as what Disk goes past now. So no widget gets a new number.
    @Test func aDraggedWidgetCanGetItsOldNumberAgain() {
        for (width, neighbor, place) in [(33, .ice, nil), (34, .divider, .putAway)] as [(CGFloat, FakeMac.Name, MenuBarPlace?)] {
            let mac = mac([.cpu, .gpu, .disk], FakeMac.glyphs.merging([.gpu: width]) { $1 })
            mac.settle()
            mac.drag(.app("visible 2"), .left, of: .app("visible 9"))
            mac.show([.cpu, .disk])
            mac.settle()
            let positions = [.cpu, .disk].map(mac.places.position)
            mac.drag(.widget(.disk), .left, of: neighbor)
            #expect([.cpu, .disk].map(mac.places.position) == positions)
            mac.settle()
            #expect(mac.places.current[.disk] == place)
        }
    }

    /// It passes no icon that's still in view then, but it gets a new number.
    @Test func aWidgetBesideTheDividerCanBePutAway() {
        let mac = mac([.cpu, .gpu])
        mac.settle()
        mac.drag(.widget(.gpu), .left, of: .ice)
        mac.settle()
        mac.drag(.widget(.gpu), .left, of: .divider)
        #expect(mac.settle().putAway == [.gpu])
    }

    /// A widget that waits has no number after a restart, until someone drags an icon.
    @Test func aDraggedWidgetCanGetItsFirstNumber() {
        let mac = FakeMac()
        mac.show([.network])
        mac.settle()
        mac.quitIce()
        mac.quitBoxtop()
        mac.startBoxtop()
        mac.settle()
        #expect(mac.places.current[.network] == .waiting && mac.places.position(of: .network) == nil)
        mac.drag(.widget(.network), .left, of: .app("visible 8"))
        mac.settle()
        #expect(mac.places.current.isEmpty)
        // So it isn't taken out and put back in.
        mac.show([.cpu, .network])
    }

    /// Boxtop puts a widget beside the place of one that's off. That's out of view by now, since the
    /// user has hidden other icons. A drag before the next look doesn't mean the user hid it.
    @Test func onlyWidgetsSeenInViewCanBePutAway() {
        let mac = mac([.cpu])
        mac.settle()
        mac.show([])
        for index in 1...5 { mac.drag(.app("visible \(index)"), .left, of: .app("hidden 3")) }
        mac.show([.gpu])
        #expect(mac.look().plan.places[.gpu] == .placed && mac.inView.isEmpty)
        mac.drag(.app("visible 8"), .left, of: .app("visible 9"))
        #expect(mac.settle().hidden == [.gpu])
        mac.drag(.widget(.gpu), .right, of: .ice)
        #expect(mac.settle().missing.isEmpty)
        mac.drag(.widget(.gpu), .left, of: .app("hidden 3"))
        #expect(mac.settle().putAway == [.gpu])
    }

    /// The next click in Settings may come before Boxtop has seen the drag, above all while the hidden
    /// section is open.
    @Test func aWidgetJustDraggedIntoViewStaysThere() {
        for isOpen in [false, true] {
            let mac = FakeMac()
            mac.show([.network])
            mac.settle()
            mac.isOpen = isOpen
            mac.settle()
            mac.drag(.widget(.network), .left, of: .app("visible 4"))
            mac.show([.gpu, .network])
            #expect(mac.on == [.gpu, .network])
            mac.isOpen = false
            #expect(mac.settle().missing.isEmpty)
            #expect(mac.inView == [.gpu, .network] && mac.places.current == [.gpu: .placed])
        }
    }

    /// Boxtop has just made room for Disk, and the user wants Power back right away. In its old place
    /// it gets its old number, too.
    @Test func aWidgetDraggedRightBackStaysThere() {
        for turnsOn in [false, true] {
            let mac = mac([.cpu, .memory, .power])
            mac.settle()
            mac.drag(.app("visible 10"), .left, of: .app("visible 2"))
            mac.settle()
            let place = mac.places.position(of: .power)
            mac.show([.cpu, .memory, .disk, .power])
            mac.look()
            #expect(mac.inView == [.cpu, .memory, .disk] && mac.places.current[.power] == .waiting)
            mac.drag(.widget(.power), .left, of: .widget(.memory))
            #expect(mac.places.position(of: .power) == place)
            if turnsOn { mac.show([.cpu, .gpu, .memory, .disk, .power]) }
            mac.settle()
            #expect(mac.inView == [.cpu, .memory, .power])
            #expect(mac.places.current[.power] == nil && mac.missingApps.isEmpty)
        }
    }

    /// Any drag gives the widgets in the hidden section new numbers too. Turned off right after that,
    /// one of them mustn't come back there: by then the place could be in view, in front of Ice's icon.
    @Test func aHiddenPlaceIsNotKept() {
        for isOpen in [false, true] {
            let mac = mac([.cpu, .network, .power])
            mac.settle()
            mac.addApp("call", width: 60, position: 300)
            mac.settle()
            #expect(mac.places.current == [.network: .placed, .power: .waiting])
            mac.isOpen = isOpen
            mac.settle()
            mac.drag(.app("visible 3"), .left, of: .app("visible 7"))
            mac.show([.cpu, .network])
            #expect(mac.places.kept.isEmpty)
        }
    }

    /// Ice has quit, and the next click in Settings comes before Boxtop has seen the drag.
    @Test func aWidgetJustDraggedStaysThereWithoutTheManager() {
        let mac = mac([.cpu, .disk], FakeMac.glyphs)
        mac.settle()
        mac.quitIce()
        mac.settle()
        mac.drag(.widget(.disk), .left, of: .app("visible 4"))
        let place = mac.places.position(of: .disk)
        mac.show([.cpu, .gpu, .disk])
        mac.settle()
        #expect(mac.places.position(of: .disk) == place && mac.inView == [.disk, .cpu, .gpu])
    }

    /// An icon as wide as what Disk goes past has come into view since the last drag.
    @Test func aWidgetDraggedIntoViewCanGetItsOldNumberAgain() {
        let mac = mac([.cpu, .gpu, .memory, .disk])
        for index in 0..<4 { mac.quitApp("hidden \(index)") }
        mac.settle()
        mac.drag(.app("visible 2"), .left, of: .app("visible 9"))
        mac.settle()
        let place = mac.places.position(of: .disk)
        // Memory, which is 99 pt wide, makes way. The open divider is 1 pt wide.
        mac.addApp("call", width: 100, position: 100)
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu])
        mac.drag(.widget(.disk), .left, of: .ice)
        #expect(mac.places.position(of: .disk) == place)
        mac.settle()
        #expect(mac.inView == [.cpu, .disk] && mac.places.current[.disk] == nil && mac.missingApps.isEmpty)
    }

    @Test func theOthersStayBoxtopsWhenTheirNeighborMoves() {
        let mac = mac()
        mac.settle()
        mac.drag(.widget(.cpu), .left, of: .app("visible 0"))
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
        #expect(mac.places.current[.gpu] == .placed && mac.places.current[.memory] == .placed)
    }

    @Test func aWidgetDraggedIntoAFullMenuBarStaysThere() {
        let mac = mac()
        mac.settle()
        mac.drag(.widget(.disk), .left, of: .app("visible 7"))
        #expect(mac.settle().noRoom == [.memory, .network, .power, .temperature])
        #expect(mac.inView == [.disk, .cpu, .gpu] && mac.missingApps.isEmpty)
        #expect(mac.places.current[.disk] == nil)
    }

    @Test func aWidgetTheUserPutAwayStaysAway() {
        let mac = mac([.cpu, .gpu, .memory])
        mac.settle()
        mac.drag(.widget(.gpu), .left, of: .app("hidden 2"))
        #expect(mac.settle().putAway == [.gpu])
        // Other drags, a restart of either app and more room change nothing about that.
        mac.drag(.app("visible 3"), .left, of: .app("visible 7"))
        #expect(mac.settle().putAway == [.gpu])
        mac.quitBoxtop()
        mac.startBoxtop()
        #expect(mac.settle().putAway == [.gpu])
        mac.quitIce()
        #expect(mac.settle().missing.isEmpty)
        mac.startIce()
        #expect(mac.settle().putAway == [.gpu])
        mac.show([.cpu, .gpu, .memory], FakeMac.glyphs)
        #expect(mac.settle().putAway == [.gpu])
        // Back in view, by hand or by turning it off and on.
        let byHand = mac.places.current
        mac.show([.cpu, .memory])
        mac.show([.cpu, .gpu, .memory])
        mac.settle()
        #expect(byHand[.gpu] == .putAway && mac.inView == [.cpu, .gpu, .memory])
        mac.drag(.widget(.gpu), .left, of: .app("hidden 2"))
        mac.settle()
        mac.drag(.widget(.gpu), .left, of: .app("visible 5"))
        #expect(mac.settle().missing.isEmpty)
        #expect(mac.inView == [.gpu, .cpu, .memory] && mac.places.current[.gpu] == nil)
    }

    /// Boxtop has never seen the divider wide then, so it goes by the width of an open one.
    @Test func aWidgetPutAwayStaysAwayWhenBoxtopStartsWithTheSectionOpen() {
        for (alwaysHides, widths) in [(false, FakeMac.full), (false, FakeMac.glyphs), (true, FakeMac.full), (true, FakeMac.glyphs)] {
            for restart in [{ $0.quitBoxtop(); $0.startBoxtop() }, { $0.quitIce(); $0.startIce() }] as [(FakeMac) -> Void] {
                let mac = mac([.cpu, .gpu, .memory], widths, alwaysHides: alwaysHides)
                mac.settle()
                mac.drag(.widget(.gpu), .left, of: .app("hidden 2"))
                mac.settle()
                restart(mac)
                mac.isOpen = true
                #expect(mac.settle().moves.isEmpty && !mac.isPaused)
                mac.isOpen = false
                #expect(mac.settle().putAway == [.gpu] && mac.inView == [.cpu, .memory])
            }
        }
    }

    /// Without the manager, what it hid is in view, also what the user had put away.
    @Test func aWidgetPutAwayCanGetAPlaceWithoutTheManager() {
        let mac = mac([.cpu, .gpu, .memory], FakeMac.glyphs)
        mac.settle()
        mac.drag(.widget(.gpu), .left, of: .app("hidden 2"))
        mac.settle()
        mac.quitIce()
        mac.settle()
        // It's still put away when only its neighbor moves.
        mac.drag(.app("hidden 1"), .left, of: .widget(.gpu))
        mac.settle()
        mac.startIce()
        #expect(mac.settle().putAway == [.gpu])
        mac.quitIce()
        mac.settle()
        mac.drag(.widget(.gpu), .left, of: .app("visible 4"))
        mac.settle()
        let place = mac.places.position(of: .gpu)
        mac.show([.cpu, .memory])
        mac.show([.cpu, .gpu, .memory])
        #expect(mac.places.position(of: .gpu) == place && mac.inView.first == .gpu)
    }

    @Test func aWidgetTheUserMovedComesBackToItsPlace() {
        for hasIce in [true, false] {
            let mac = FakeMac(hasIce: hasIce)
            mac.show([.cpu, .power])
            mac.settle()
            mac.drag(.widget(.cpu), .left, of: .app("visible 4"))
            mac.settle()
            let place = mac.places.position(of: .cpu)
            for shown: Set<MenuBarWidget> in [[.power], [.power, .cpu], [], [.cpu]] {
                mac.show(shown)
                mac.settle()
            }
            #expect(mac.places.position(of: .cpu) == place && mac.inView == [.cpu], "with Ice: \(hasIce)")
            #expect(mac.places.current.isEmpty && mac.places.kept[.cpu] == nil)
        }
    }

    // MARK: List order

    @Test func aPlaceBoxtopChoseIsNotKept() {
        // GPU's old place is taken by the time it's back, and beside CPU is still right for it.
        let mac = mac([.cpu, .gpu], FakeMac.glyphs)
        mac.settle()
        mac.show([.cpu, .memory])
        mac.settle()
        mac.show([.cpu, .gpu, .memory])
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
        #expect(Set([.cpu, .gpu, .memory].map { mac.places.position(of: $0) }).count == 3)
        // Power has just made way for Disk.
        let full = self.mac([.cpu, .memory, .power])
        full.settle()
        full.show([.cpu, .memory, .disk, .power])
        full.look()
        #expect(full.places.position(of: .power) == MenuBarPlan.away(.power))
        full.show([.cpu, .memory, .disk])
        #expect(full.places.kept.isEmpty)
    }

    @Test func aWidgetGoesWhereOneThatIsOffWas() {
        let mac = mac([.cpu, .gpu])
        mac.settle()
        mac.show([.gpu])
        mac.settle()
        mac.show([])
        mac.show([.gpu])
        mac.settle()
        #expect(mac.inView == [.gpu])
        mac.show([.cpu, .gpu])
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu])
    }

    @Test func aWidgetGoesRightOfAllThatComeAfterIt() {
        let mac = FakeMac()
        mac.show([.disk, .power], FakeMac.glyphs)
        mac.settle()
        mac.drag(.widget(.disk), .right, of: .ice)
        mac.settle()
        #expect(mac.inView == [.disk, .power])
        mac.show([.gpu, .disk, .power])
        mac.settle()
        mac.show([.cpu, .gpu, .disk, .power])
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .disk, .power])
    }

    @Test func aWidgetThatComesBackKeepsListOrder() {
        // With CPU off, GPU goes right of Memory, but not where CPU comes back to.
        let mac = mac([.cpu, .memory])
        mac.settle()
        mac.show([.memory])
        mac.show([.gpu, .memory])
        mac.settle()
        #expect(mac.inView == [.gpu, .memory])
        mac.show([.cpu, .gpu, .memory])
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
    }

    // MARK: Nothing to go by

    @Test func nothingInViewMeansNothingToGoBeside() {
        let mac = FakeMac()
        mac.show([.cpu, .gpu])
        let plan = mac.settle()
        #expect(mac.inView.isEmpty && plan.hidden == [.cpu, .gpu] && plan.missing.count == 2)
    }

    @Test func theOthersFollowTheFirstOneInView() {
        for (first, inView) in [(MenuBarWidget.cpu, [MenuBarWidget.cpu, .gpu, .memory]), (.network, [.cpu, .network])] {
            let mac = FakeMac()
            mac.show(all)
            mac.settle()
            mac.drag(.widget(first), .right, of: .ice)
            mac.settle()
            #expect(mac.inView == inView && mac.missingApps.isEmpty)
        }
    }

    @Test func aMacThatIgnoresPositionsIsLeftAlone() {
        let mac = mac()
        mac.goesByPosition = false
        let plan = mac.settle()
        #expect(mac.inView == [.cpu])
        #expect(plan.hidden.isSuperset(of: [.gpu, .memory]))
        #expect(mac.settle().moves.isEmpty)
        // What the user then moves into view by hand is the user's.
        mac.drag(.widget(.gpu), .right, of: .ice)
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu] && mac.places.current[.gpu] == nil)
    }

    @Test func aMacThatTakesItsTimeIsNoUser() {
        let mac = mac()
        mac.goesByPosition = false
        mac.settle()
        #expect(mac.places.current[.gpu] == .waiting)
        mac.catchUp()
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
        #expect(mac.places.current[.gpu] == .placed && mac.places.current[.memory] == .placed)
    }

    /// Network makes way for Memory, and macOS moves both late. Memory is still Boxtop's, and makes way too.
    @Test func aWidgetThatArrivesLateStillMakesWay() {
        for looks in 0...4 {
            let mac = mac([.cpu, .network])
            mac.addApp("call", width: 56, position: 300)
            mac.settle()
            mac.goesByPosition = false
            mac.show([.cpu, .memory, .network])
            for _ in 0..<looks { mac.look() }
            mac.catchUp()
            mac.settle()
            #expect(mac.inView == [.cpu, .memory] && mac.places.current[.memory] == .placed, "\(looks) looks")
            mac.addApp("another", width: 130, position: 300)
            mac.settle()
            #expect(mac.inView == [.cpu] && mac.missingApps.isEmpty, "\(looks) looks")
        }
    }

    /// Meanwhile the user turns on Power, which goes back to the place they gave it. Nothing was dragged.
    @Test func aWidgetThatComesBackIsNoDrag() {
        let mac = mac([.cpu, .power], FakeMac.glyphs)
        mac.settle()
        mac.drag(.widget(.power), .left, of: .app("visible 4"))
        mac.settle()
        mac.show([.cpu])
        mac.goesByPosition = false
        mac.show([.cpu, .gpu])
        mac.settle()
        mac.show([.cpu, .gpu, .power])
        mac.catchUp()
        mac.settle()
        #expect(mac.inView == [.power, .cpu, .gpu] && mac.places.current == [.gpu: .placed])
    }

    /// As in macOS with a right-to-left language: the clock on the left, and what Ice hides beyond the right edge.
    @Test func aMirroredMenuBarIsLeftAlone() {
        func icon(_ id: Int, _ x: CGFloat, _ width: CGFloat, _ isDrawn: Bool, _ widget: MenuBarWidget? = nil) -> MenuBarIcon {
            MenuBarIcon(id: id, x: x, width: width, isDrawn: isDrawn, widget: widget)
        }
        func plan(_ bar: [MenuBarIcon]) -> MenuBarPlan {
            MenuBarPlan(for: [.cpu, .gpu], in: bar, on: FakeMac.display, room: 800, places: [.cpu: .placed], saved: [.cpu: 576],
                        kept: [:], last: MenuBarView(), mayPlace: true)
        }
        let hidden = plan([icon(5, 5270, 98, false, .gpu), icon(4, 254, 5016, false), icon(3, 221, 33, true), icon(2, 123, 98, true, .cpu), icon(1, -2, 125, true)])
        #expect(hidden.moves.isEmpty && hidden.places == [.cpu: .placed] && hidden.missing == [.gpu: .hidden])
        let crowded = plan([icon(4, 920, 98, false, .gpu), icon(3, 700, 98, true, .cpu), icon(1, -2, 125, true)])
        #expect(crowded.moves.isEmpty && crowded.missing == [.gpu: .noRoom])
    }

    // MARK: The manager

    @Test func nothingMovesWhileTheHiddenSectionIsOpen() {
        // Other managers may have a wider divider then.
        for (alwaysHides, openWidth) in [(false, 1), (true, 1), (false, 20), (true, 20)] as [(Bool, CGFloat)] {
            for widths in [FakeMac.full, FakeMac.glyphs] {
                let mac = mac(all, widths, alwaysHides: alwaysHides)
                mac.openWidth = openWidth
                mac.settle()
                let places = mac.places.current, inView = mac.inView
                mac.isOpen = true
                let plan = mac.settle()
                #expect(plan.moves.isEmpty && plan.places == places)
                // Some of the hidden widgets may have room for now. It's still why the others are missing.
                #expect(plan.hidden.isEmpty && plan.noRoom == all.subtracting(mac.inView))
                mac.isOpen = false
                #expect(mac.settle().moves.isEmpty)
                #expect(mac.inView == inView && mac.places.current == places)
            }
        }
    }

    /// Only in view can a narrow icon be the divider of an open section.
    @Test func aNarrowIconInTheHiddenSectionChangesNothing() {
        let mac = mac()
        mac.addApp("narrow", width: 1, position: 5_800)
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
    }

    /// Ice can have a second divider, for icons that stay hidden when it shows the others.
    @Test func anAlwaysHiddenSectionComesAndGoes() {
        let mac = mac()
        mac.settle()
        let places = mac.places.current
        for shows in [true, false, true] {
            mac.showAlwaysHiddenSection(shows)
            #expect(mac.settle().moves.isEmpty && mac.places.current == places)
            mac.isOpen = true
            #expect(mac.settle().moves.isEmpty && mac.places.current == places)
            mac.showAlwaysHiddenSection(!shows)
            #expect(mac.settle().moves.isEmpty && mac.places.current == places)
            mac.showAlwaysHiddenSection(shows)
            mac.isOpen = false
            #expect(mac.settle().moves.isEmpty && mac.places.current == places)
        }
    }

    @Test func withoutAManagerNothingMovesAndWhatDoesNotFitHasNoRoom() {
        let mac = FakeMac(hasIce: false)
        mac.show(all)
        let plan = mac.settle()
        #expect(plan.moves.isEmpty && plan.places.isEmpty && plan.hidden.isEmpty)
        #expect(!plan.noRoom.isEmpty)
    }

    /// Without it, the hidden widgets are at the left end, and other icons may be moved. When it's
    /// back, they're hidden again, but not because the user wanted that.
    @Test func widgetsComeBackAfterAPauseOfTheManager() {
        for widths in [FakeMac.full, FakeMac.glyphs] {
            let mac = mac(all, widths)
            mac.settle()
            let inView = mac.inView
            mac.quitIce()
            #expect(mac.settle().moves.isEmpty)
            mac.drag(.app("visible 2"), .left, of: .app("visible 9"))
            #expect(mac.settle().moves.isEmpty)
            // The last drag may be just before that.
            mac.drag(.app("visible 9"), .left, of: .app("visible 2"))
            mac.startIce()
            #expect(mac.settle().putAway.isEmpty)
            #expect(mac.inView == inView && mac.missingApps.isEmpty)
        }
    }

    /// Without a drag the widgets keep their numbers, so it wasn't the user who hid Power.
    @Test func widgetsComeBackWhenTheManagerMovesItsDivider() {
        let mac = mac([.cpu, .power])
        mac.settle()
        mac.drag(.widget(.power), .right, of: .divider)
        mac.settle()
        #expect(mac.places.current.isEmpty)
        mac.moveDivider(to: mac.places.position(of: .power)! - 1)
        #expect(mac.inView == [.cpu])
        #expect(mac.settle().missing.isEmpty)
        #expect(mac.inView == [.cpu, .power] && mac.places.current == [.power: .placed])
    }

    /// The numbers of the other icons change, and those of the widgets don't.
    @Test func widgetsComeBackAfterADragWithoutBoxtop() {
        let mac = mac()
        mac.settle()
        // The hidden widgets get numbers just above the divider's.
        mac.drag(.app("visible 3"), .left, of: .app("visible 7"))
        mac.settle()
        mac.quitBoxtop()
        mac.addApp("new", width: 90, position: 100)
        mac.drag(.app("visible 2"), .left, of: .app("visible 9"))
        mac.startBoxtop()
        #expect(mac.settle().putAway.isEmpty)
        #expect(mac.inView == [.cpu, .gpu] && mac.missingApps.isEmpty)
    }

    /// Here the user has put CPU right beside the divider, and drags something while Boxtop isn't
    /// running. After that both have the same number. Then there's no place in view beside CPU, and
    /// macOS may even sort CPU behind the divider. The next drag sorts that out.
    @Test func aWidgetWithTheDividersNumber() {
        let mac = mac([.cpu])
        mac.settle()
        mac.drag(.widget(.cpu), .right, of: .divider)
        mac.show([.cpu, .gpu, .memory], FakeMac.glyphs)
        mac.settle()
        #expect(mac.inView == [.cpu, .gpu, .memory])
        mac.quitBoxtop()
        mac.drag(.app("visible 3"), .left, of: .app("visible 7"))
        mac.startBoxtop()
        #expect(mac.dividerIsTooClose)
        #expect(mac.settle().hidden == [.cpu, .gpu, .memory])
        mac.drag(.widget(.cpu), .right, of: .divider)
        #expect(mac.settle().missing.isEmpty)
        #expect(mac.inView == [.cpu, .gpu, .memory])
    }

    /// In 1.2.2, widgets had whatever place macOS or the user gave them. A ⌘-drag had given numbers
    /// to the hidden ones too, also to those that were turned off later.
    @Test func widgetsHiddenByAnOlderVersionComeIntoView() {
        for isOpenAtFirst in [false, true] {
            let mac = mac()
            mac.drag(.app("visible 3"), .left, of: .app("visible 7"))
            mac.show(all.subtracting([.memory]))
            mac.quitBoxtop()
            mac.places.current = [:]
            #expect(mac.places.kept.keys.contains(.memory) && mac.places.position(of: .gpu) != nil)
            mac.isOpen = isOpenAtFirst
            mac.startBoxtop()
            mac.settle()
            mac.isOpen = false
            mac.settle()
            #expect(mac.inView == [.cpu, .gpu, .disk])
            mac.show(all)
            #expect(mac.settle().noRoom == [.disk, .network, .power, .temperature])
            #expect(mac.inView == [.cpu, .gpu, .memory])
        }
    }

    /// The place of one that's off can be out of view itself.
    @Test func theRightmostKeptPlaceCounts() {
        let mac = mac([.cpu])
        mac.settle()
        mac.show([])
        mac.places.defaults.set(["cpu": 576.0, "gpu": 9_000, "disk": 10_000], forKey: "menuBarPositions")
        mac.show([.memory])
        mac.settle()
        #expect(mac.inView == [.memory])
    }

    @Test func withoutTheManagerWidgetsGoBackToListOrder() {
        let mac = mac(all, FakeMac.glyphs)
        mac.settle()
        mac.show(all, FakeMac.full)
        mac.settle()
        #expect(mac.places.current[.temperature] == .waiting)
        mac.quitIce()
        for index in 0..<4 { mac.quitApp("hidden \(index)") }
        mac.settle()
        mac.drag(.app("visible 2"), .left, of: .app("visible 9"))
        mac.settle()
        mac.show(all.subtracting([.gpu, .disk]), FakeMac.glyphs)
        mac.settle()
        mac.show(all)
        mac.settle()
        #expect(mac.inView == MenuBarWidget.allCases)
        // One that the user moves now has a place of its own.
        mac.drag(.widget(.power), .left, of: .app("visible 5"))
        mac.settle()
        let place = mac.places.position(of: .power)
        mac.show(all.subtracting([.power]))
        mac.show(all)
        #expect(mac.places.position(of: .power) == place)
        #expect(mac.inView.first == .power)
    }

    // MARK: Anything else

    /// Whatever happens to the menu bar, Boxtop comes to rest within a few looks, leaves widgets the
    /// user moved alone, hides none for good, and doesn't keep other icons out while it could make
    /// way. Things also happen between two looks, and macOS may take its time to move widgets.
    /// MENU_BAR_RUNS=<number> makes it try more. In hundreds of thousands there's one known failure:
    /// two widgets can end up out of list order when macOS moves them late.
    @Test(arguments: UInt64(1)...8) func anySequenceEndsWell(seed: UInt64) {
        var random = SplitMix(seed: seed)
        let runs = ProcessInfo.processInfo.environment["MENU_BAR_RUNS"].flatMap(Int.init) ?? 60
        for run in 0..<runs {
            let shown = MenuBarWidget.allCases.filter { _ in Bool.random(using: &random) }
            let mac = mac(Set(shown).union([.cpu]), Bool.random(using: &random) ? FakeMac.full : FakeMac.glyphs, alwaysHides: Bool.random(using: &random))
            mac.settle()
            var hasMovedWidgets = false, history: [String] = []
            for _ in 0..<Int.random(in: 1...20, using: &random) {
                history.append(change(mac, &hasMovedWidgets, &random))
                // Sometimes the next thing happens before Boxtop is done.
                let looks = Int.random(in: 0...8, using: &random), isSlow = Int.random(in: 0..<4, using: &random) == 0
                if looks < 3 { history.append("\(looks) looks") } else if isSlow { history.append("slowly") }
                let comment = "Seed \(seed), run \(run): \(history.joined(separator: ", "))"
                if looks >= 3 { mac.goesByPosition = !isSlow }
                for _ in 0..<looks where looks < 3 || isSlow { mac.look(comment) }
                guard looks >= 3 else { continue }
                mac.catchUp()
                let plan = mac.settle(comment)
                check(mac, plan, inListOrder: !hasMovedWidgets, comment)
            }
        }
    }

    /// Changes something about the menu bar, and says what.
    private func change(_ mac: FakeMac, _ hasMovedWidgets: inout Bool, _ random: inout SplitMix) -> String {
        let widget = MenuBarWidget.allCases.randomElement(using: &random)!
        switch Int.random(in: 0..<21, using: &random) {
        case 0...2:
            mac.show(mac.on.symmetricDifference([widget]))
            return "toggle \(widget)"
        case 3, 4:
            mac.show(mac.on, [widget: (Bool.random(using: &random) ? FakeMac.full : FakeMac.glyphs)[widget]!])
            return "resize \(widget)"
        case 5, 6:
            let app = "app \(Int.random(in: 1...3, using: &random))"
            mac.addApp(app, width: CGFloat(Int.random(in: 24...130, using: &random)),
                       position: Bool.random(using: &random) ? Double(Int.random(in: 1...600, using: &random)) : nil)
            return app
        case 7:
            let app = Int.random(in: 1...3, using: &random)
            mac.quitApp("app \(app)")
            return "quit app \(app)"
        case 8:
            // Boxtop looks while the section is open, too.
            mac.isOpen.toggle()
            return mac.isOpen ? "open" : "close"
        case 9:
            mac.showAlwaysHiddenSection(!mac.icons.contains { $0.name == .alwaysHiddenDivider })
            return "always hidden section"
        case 10:
            lookOnceMore(mac)
            if mac.hasManager { mac.quitIce() } else { mac.startIce() }
            mac.moveDividerAway()
            return mac.hasManager ? "Ice starts" : "Ice quits"
        case 11, 12:
            lookOnceMore(mac)
            mac.quitBoxtop()
            // The user may drag icons while it isn't running.
            let drags = Bool.random(using: &random)
            if drags { drag(mac, &hasMovedWidgets, &random) }
            mac.startBoxtop()
            mac.moveDividerAway()
            // It looks for the first time before anyone can drag something.
            mac.look()
            return drags ? "relaunch after a drag" : "relaunch"
        case 13:
            mac.endPause()
            return "later"
        case 14:
            mac.menus = Bool.random(using: &random) ? 0 : CGFloat(Int.random(in: 20...300, using: &random))
            return "menus \(Int(mac.menus)) pt"
        default:
            return drag(mac, &hasMovedWidgets, &random)
        }
    }

    /// Before one of the apps quits. If Boxtop doesn't get to look at the bar with the section
    /// closed, it never learns what the user did.
    private func lookOnceMore(_ mac: FakeMac) {
        guard mac.hasUnseenDrag else { return }
        mac.isOpen = false
        mac.look()
    }

    /// ⌘-drags one icon that's drawn beside another. The clock stays where it is, and the dividers are too narrow to grab.
    @discardableResult private func drag(_ mac: FakeMac, _ hasMovedWidgets: inout Bool, _ random: inout SplitMix) -> String {
        let drawn = mac.layout(isOpen: true).filter(\.icon.isDrawn).map(\.name).filter { $0 != .app("visible 0") }
        guard let icon = drawn.filter({ !$0.isDivider }).randomElement(using: &random),
              let neighbor = drawn.filter({ $0 != icon }).randomElement(using: &random) else { return "no drag" }
        // Boxtop has to see a widget in its old place and in the new one to know who moved it. The new
        // one is enough when it was hidden.
        if icon.widget != nil { mac.look() }
        let wasInView = icon.widget.map(mac.inView.contains) ?? false
        mac.drag(icon, .left, of: neighbor)
        if wasInView { mac.look() }
        // With one that's off, the new numbers aren't those of the place it comes back to.
        if icon.widget != nil || !mac.places.kept.isEmpty { hasMovedWidgets = true }
        return "drag \(icon) left of \(neighbor)"
    }

    private func check(_ mac: FakeMac, _ plan: MenuBarPlan, inListOrder: Bool, _ comment: String) {
        #expect(plan.moves.isEmpty, "\(comment)")
        #expect(Set(plan.missing.keys) == mac.on.subtracting(mac.inView), "in view \(mac.inView), missing \(plan.missing). \(comment)")
        #expect(Set(mac.places.kept.keys).isDisjoint(with: mac.on), "\(comment)")
        #expect(Set(mac.places.current.keys).isSubset(of: mac.on), "\(mac.places.current). \(comment)")
        guard mac.hasManager, !mac.isOpen else { return }
        if inListOrder { #expect(mac.inView == mac.inView.sorted { $0.order < $1.order }, "\(comment)") }

        // Only what the user hid stays hidden.
        let bar = mac.layout(), end = bar.firstIndex { $0.icon.width > 2_000 }!
        let view = bar[..<end], places = mac.places.current
        let putAway = Set(places.filter { $0.value == .putAway }.keys)
        #expect(putAway == mac.putAwayByUser, "put away \(putAway), by the user \(mac.putAwayByUser). \(comment)")
        let inFront = view.compactMap(\.name.widget)
        #expect(mac.on.subtracting(inFront) == Set(places.filter { $0.value != .placed }.keys), "\(places), in front \(inFront). \(comment)")
        // The user has only moved CPU so far.
        if mac.drags == 1 { #expect(inFront.allSatisfy { $0 == .cpu || places[$0] == .placed }, "\(places), in front \(inFront). \(comment)") }

        if view.allSatisfy(\.icon.isDrawn) {
            // No waiting widget would fit, even if others made way.
            guard !mac.isPaused, let first = MenuBarWidget.allCases.first(where: { mac.on.contains($0) && places[$0] == .waiting }) else { return }
            guard !inFront.isEmpty else { return }
            let width = bar.first { $0.name == .widget(first) }!.icon.width
            let later = view.filter { entry in entry.name.widget.map { $0.order > first.order && places[$0] == .placed } ?? false }
            let room = FakeMac.display.room - (FakeMac.display.frame.maxX - view.last!.icon.x)
            #expect(width > room + later.reduce(0) { $0 + $1.icon.width }, "\(first) would fit. \(comment)")
        } else {
            // All widgets in view are the user's, or it's the last one.
            let placed = inFront.filter { places[$0] == .placed }
            #expect(placed.isEmpty || inFront.count == 1, "\(placed) could make way. \(comment)")
        }
    }
}

@Suite struct MenuBarIconTests {
    private func icon(_ x: CGFloat, _ width: CGFloat, _ isDrawn: Bool = true, top: CGFloat = 1329, owner: Int = 1) -> MenuBarIcon {
        MenuBarIcon(id: Int(x), owner: owner, x: x, width: width, top: top, isDrawn: isDrawn)
    }
    private func frame(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 1290, width: width, height: 39) }
    private let display = CGRect(x: 0, y: 0, width: 2056, height: 1329)

    /// A measured menu bar: CPU in view, GPU in Ice's hidden section, left of the wide divider.
    @Test func widgetsAreFoundByPlace() {
        let windows = [icon(1934, 124), icon(1810, 124), icon(1712, 98), icon(1679, 33), icon(-3337, 5016, false), icon(-3435, 98, false), icon(-3468, 33, false)]
        let bar = MenuBarIcon.bar(with: [.cpu: frame(1712.4, 98.6), .gpu: frame(-3435, 98), .disk: frame(1712, 121)], among: windows.reversed(), displays: [display])
        #expect(bar.map(\.widget) == [nil, nil, .cpu, nil, nil, .gpu, nil])
        #expect(bar.map(\.x) == windows.map(\.x))
        #expect(MenuBarIcon.bar(with: [.cpu: frame(900, 98)], among: windows, displays: [display]).isEmpty)
        #expect(MenuBarIcon.bar(with: [:], among: windows, displays: [display]).isEmpty)
    }

    /// While Ice shows its hidden section, the divider is 1 pt wide.
    @Test func aNarrowDividerIsFoundToo() {
        let windows = [icon(1712, 98), icon(1679, 33), icon(1678, 1, false), icon(1645, 33), icon(1613, 32)]
        for windows in [windows, windows.reversed()] {
            for widget in [frame(1712, 98), frame(1613, 32)] {
                #expect(MenuBarIcon.bar(with: [.cpu: widget], among: windows, displays: [display]).map(\.width) == [98, 33, 1, 33, 32])
            }
        }
    }

    /// Ice's overlay, a leftover window in the same place, one without a width, and an app's own
    /// beside the notch that ends where an icon begins.
    @Test func otherWindowsAtTheTopAreLeftOut() {
        let icons = [icon(1934, 124), icon(1836, 98), icon(1803, 33), icon(-3213, 5016, false)]
        let strays = [icon(0, 2056), icon(1836, 98, false), icon(1934, 0), icon(1183, 620, owner: 2)]
        let bar = MenuBarIcon.bar(with: [.cpu: frame(1836, 98)], among: strays + icons, displays: [display])
        #expect(bar.map(\.x) == icons.map(\.x) && bar.map(\.width) == icons.map(\.width))
        #expect(bar[1].isDrawn && bar[1].widget == .cpu)
    }

    /// Before macOS 26, icons belong to their apps.
    @Test func iconsCanBelongToTheirApps() {
        let icons = [icon(1934, 124, owner: 7), icon(1836, 98, owner: Int(getpid())), icon(1803, 33, owner: 8), icon(-3213, 5016, false, owner: 8)]
        let bar = MenuBarIcon.bar(with: [.cpu: frame(1836, 98)], among: icons, displays: [display])
        #expect(bar.map(\.x) == icons.map(\.x))
    }

    /// A second display to the right, where another overlay begins at this one's edge, and one below, with the same icons.
    @Test func everyDisplayHasItsOwnMenuBar() {
        let left = CGRect(x: 0, y: 0, width: 2560, height: 1440), right = CGRect(x: 2560, y: 0, width: 2560, height: 1440)
        let below = CGRect(x: 500, y: -1329, width: 2056, height: 1329)
        let icons = [icon(2436, 124, top: 1440), icon(2338, 98, top: 1440), icon(2305, 33, top: 1440)]
        let others = [icon(0, 2560, top: 1440), icon(2560, 2560, top: 1440), icon(4996, 124, top: 1440),
                      icon(2434, 124, top: 0), icon(2338, 98, top: 0), icon(2436, 124, top: 0), icon(500, 2056, top: 0)]
        let cpu = [MenuBarWidget.cpu: CGRect(x: 2338, y: 1401, width: 98, height: 39)]
        for windows in [icons + others, others + icons, (others + icons).reversed()] {
            let bar = MenuBarIcon.bar(with: cpu, among: windows, displays: [left, right, below])
            #expect(bar.map(\.x) == icons.map(\.x) && bar.allSatisfy { $0.top == 1440 })
        }
        let displays = [left, right, below].map { MenuBarDisplay(frame: $0) }
        #expect(displays.map { $0.shows(icons[1]) } == [true, false, false])
        // With a notch, icons start 2 pt beyond the edge.
        #expect(MenuBarDisplay(frame: display).shows(icon(1925, 133)) && !MenuBarDisplay(frame: display).shows(icon(1930, 133)))
    }

    @Test func theDisplayWithTheLeastRoomCounts() {
        let notched = MenuBarDisplay(frame: display, notch: 1138), wide = MenuBarDisplay(frame: CGRect(x: 2056, y: 0, width: 2560, height: 1440))
        #expect(notched.room == 886 && wide.room == 1280)
        // CPU and 750 pt of other icons on the wide display: only one more fits beside the notch of the other one.
        let bar = [MenuBarIcon(id: 1, x: 3866, width: 750, isDrawn: true), MenuBarIcon(id: 2, x: 3831, width: 35, isDrawn: true, widget: .cpu),
                   MenuBarIcon(id: 3, x: -1185, width: 5016, isDrawn: false)]
            + [MenuBarWidget.gpu, .memory, .disk].enumerated().map { MenuBarIcon(id: 4 + $0, x: -1283 - CGFloat($0) * 98, width: 98, isDrawn: false, widget: $1) }
        for (room, count) in [(notched.room, 1), (wide.room, 3)] {
            let plan = MenuBarPlan(for: [.cpu, .gpu, .memory, .disk], in: bar, on: wide, room: room, places: [:], saved: [.cpu: 576], kept: [:],
                                   last: MenuBarView(), mayPlace: true)
            #expect(plan.moves.count == count && plan.missing.values.allSatisfy { $0 == .noRoom })
        }
    }

    /// All icons are drawn on the wide display. On the other one macOS drops those that go beyond 25 pt from the notch.
    @Test func widgetsMakeWayOnTheDisplayWithTheLeastRoom() {
        let notched = MenuBarDisplay(frame: display, notch: 1138), wide = MenuBarDisplay(frame: CGRect(x: 2056, y: 0, width: 2560, height: 1440))
        for (width, leaving) in [(893, []), (894, [.memory]), (991, [.memory]), (993, [.gpu, .memory])] as [(CGFloat, Set<MenuBarWidget>)] {
            let bar = [MenuBarIcon(id: 1, x: 4616 - width + 3 * 98, width: width - 3 * 98, isDrawn: true)]
                + [MenuBarWidget.cpu, .gpu, .memory].enumerated().map { MenuBarIcon(id: 2 + $0, x: 4616 - width + CGFloat(2 - $0) * 98, width: 98, isDrawn: true, widget: $1) }
                + [MenuBarIcon(id: 5, x: 4616 - width - 5016, width: 5016, isDrawn: false)]
            let places: [MenuBarWidget: MenuBarPlace] = [.gpu: .placed, .memory: .placed]
            func plan(room: CGFloat) -> MenuBarPlan {
                MenuBarPlan(for: [.cpu, .gpu, .memory], in: bar, on: wide, room: room, places: places, saved: [.cpu: 576, .gpu: 577, .memory: 578], kept: [:],
                            last: MenuBarView(), mayPlace: true)
            }
            let shared = plan(room: notched.room), alone = plan(room: wide.room)
            #expect(Set(shared.moves.keys) == leaving && shared.makesRoom == !leaving.isEmpty && Set(shared.missing.keys) == leaving, "\(width) pt")
            #expect(alone.moves.isEmpty && !alone.makesRoom && alone.missing.isEmpty, "\(width) pt")
        }
        // Past the middle of a display without a notch, icons are fine as long as macOS draws them.
        let small = MenuBarDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let bar = [MenuBarIcon(id: 1, x: 700, width: 740, isDrawn: true), MenuBarIcon(id: 2, x: 602, width: 98, isDrawn: true, widget: .cpu),
                   MenuBarIcon(id: 3, x: 504, width: 98, isDrawn: true, widget: .gpu), MenuBarIcon(id: 4, x: -4512, width: 5016, isDrawn: false)]
        #expect(MenuBarPlan(for: [.cpu, .gpu], in: bar, on: small, room: small.room, places: [.gpu: .placed], saved: [.cpu: 576, .gpu: 577], kept: [:],
                            last: MenuBarView(), mayPlace: true).moves.isEmpty)
    }
}

@Suite struct MenuBarPlacesTests {
    private let defaults = MemoryDefaults()
    private var places: MenuBarPlaces { MenuBarPlaces(defaults: defaults) }

    @Test func placesAreSaved() {
        places.current = [.gpu: .placed, .disk: .waiting, .power: .putAway]
        #expect(places.current == [.gpu: .placed, .disk: .waiting, .power: .putAway])
        places.current = [:]
        #expect(defaults.object(forKey: "menuBarPlaces") == nil)
        defaults.set(["gpu": "placed", "disk": "elsewhere", "toaster": "placed", "cpu": 576] as [String: Any], forKey: "menuBarPlaces")
        #expect(places.current == [.gpu: .placed])
    }

    /// As macOS writes them, and as text, which is reported for macOS 27.
    @Test func positionsAreReadInAnyForm() {
        for (saved, position) in [(Float(576), 576.0), ("320.5", 320.5), ("left", nil), (Double.nan, nil), ("inf", nil), (nil, nil)] as [(Any?, Double?)] {
            defaults.set(saved, forKey: "NSStatusItem Preferred Position Boxtop.cpu")
            #expect(places.position(of: .cpu) == position)
        }
        defaults.set(["cpu": Float(576), "gpu": "320.5", "disk": Double.infinity, "toaster": 3] as [String: Any], forKey: "menuBarPositions")
        #expect(places.kept == [.cpu: 576, .gpu: 320.5])
    }

    /// The last look with a manager and without one, and one before the user dragged something.
    private let looks = [MenuBarView(dividers: [7], positions: [.cpu: 576]), MenuBarView(positions: [.cpu: 576]),
                         MenuBarView(dividers: [7], positions: [.cpu: 500])]

    @Test func onlyThePlaceTheUserChoseIsKept() {
        for (place, isKept) in [(nil, [true, true, true]), (.placed, [false, false, false]), (.waiting, [false, false, false]),
                                (.putAway, [false, true, false])] as [(MenuBarPlace?, [Bool])] {
            for (last, isKept) in zip(looks, isKept) {
                places.setPosition(576, of: .cpu)
                places.current[.cpu] = place
                places.willRemove(.cpu, last: last)
                #expect(places.position(of: .cpu) == nil && places.current.isEmpty)
                #expect(places.kept == (isKept ? [.cpu: 576] : [:]))
                places.willAdd(.cpu)
                #expect(places.position(of: .cpu) == (isKept ? 576 : nil) && places.kept.isEmpty)
            }
        }
    }

    @Test func aWaitingWidgetStartsLeftOfEverything() {
        for (place, position) in [(nil, 900.0), (.placed, 900), (.waiting, nil), (.putAway, 900)] as [(MenuBarPlace?, Double?)] {
            places.setPosition(900, of: .cpu)
            places.current[.cpu] = place
            places.willAdd(.cpu)
            #expect(places.position(of: .cpu) == position && places.current[.cpu] == place)
        }
    }

    @Test func widgetsWithAPlaceOfTheirOwnStay() {
        #expect(looks.allSatisfy { !places.stays(.cpu, last: $0) })
        places.setPosition(576, of: .cpu)
        for (place, stays) in [(nil, [true, true, true]), (.placed, [true, false, true]), (.waiting, [false, false, true]),
                               (.putAway, [true, true, true])] as [(MenuBarPlace?, [Bool])] {
            places.current[.cpu] = place
            #expect(looks.map { places.stays(.cpu, last: $0) } == stays)
        }
    }
}
