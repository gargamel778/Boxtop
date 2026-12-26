import AppKit
import Observation
import SwiftUI

/// Boxtop's widgets in the menu bar (Settings → Menu Bar): one status item per widget that's on,
/// redrawn after every sample, each opening its panel in a popover. These are plain AppKit status
/// items: with SwiftUI's MenuBarExtra, six widgets cost about 4–5% of a core more, whatever they drew.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private unowned let state: AppState
    private let places = MenuBarPlaces()
    private var items: [MenuBarWidget: NSStatusItem] = [:]
    private var removals: [MenuBarWidget: NSKeyValueObservation] = [:]
    /// The settings at the last update.
    private var widgets: Set<MenuBarWidget> = []
    private var parts: [MenuBarWidget: MenuBarParts] = [:]
    /// Looks at the menu bar every few seconds while there are widgets in it.
    private var watch: Task<Void, Never>?
    private var lastPlan: MenuBarPlan?
    /// What the last plan that was carried out left for the next one.
    private var seen = MenuBarView()
    /// No widgets are put in view before this: some were just taken back for lack of room.
    private var pausedUntil = Date.distantPast
    private var popover: NSPopover?
    private var popoverWidget: MenuBarWidget?
    /// The widget whose panel closed last, and when. A transient popover closes on mouse-down, so
    /// the click on its own widget that closed it mustn't open it again on mouse-up.
    private var lastClosed: (widget: MenuBarWidget, time: Date)?

    init(state: AppState) {
        self.state = state
        super.init()
        observe()
    }

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        let shown = state.preferences.menuBarWidgets
        for widget in Array(items.keys) where !shown.contains(widget) { remove(widget) }
        let staying = Set(items.keys.filter { places.stays($0, last: seen) })
        let placed = MenuBarWidget.placement(shown: shown, inMenuBar: Set(items.keys), staying: staying)
        placed.forEach(remove)
        placed.forEach(add)
        for (widget, item) in items {
            item.button?.image = MenuBarImage.render(state.menuBarReading(widget))
        }
        if widgets != shown || parts != state.preferences.menuBarParts {
            widgets = shown
            parts = state.preferences.menuBarParts
            pausedUntil = .distantPast
            watchMenuBar()
        }
    }

    private func add(_ widget: MenuBarWidget) {
        places.willAdd(widget)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = MenuBarPlaces.autosaveName(widget)
        item.behavior = .removalAllowed
        // AppKit restores the visibility saved under the autosave name; the widget is on now.
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        items[widget] = item
        // ⌘-dragged out of the menu bar: the widget is off.
        removals[widget] = item.observe(\.isVisible) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let item = self.items[widget], !item.isVisible else { return }
                self.state.preferences.setMenuBar(widget, shown: false)
            }
        }
    }

    private func remove(_ widget: MenuBarWidget) {
        guard let item = items.removeValue(forKey: widget) else { return }
        removals[widget] = nil
        if popoverWidget == widget { closePanel() }
        places.willRemove(widget, last: seen)
        NSStatusBar.system.removeStatusItem(item)
        // macOS erases the position saved under the item's name when it's removed, and again when
        // it's released. Without the name, that can't hit the widget's next status item.
        item.autosaveName = nil
    }

    // MARK: Place

    /// Looks at the menu bar in a second, when new icons have their place, and then every few
    /// seconds, since other apps' icons come and go.
    private func watchMenuBar() {
        watch?.cancel()
        watch = Task { [weak self] in
            var wait = 1.0
            while true {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let next = self?.checkMenuBar() else { return }
                wait = next
            }
        }
    }

    /// Carries out the plan for the widgets, and tells Settings which ones aren't drawn.
    /// - Returns: seconds until the next look, or nil when there's nothing to look at.
    private func checkMenuBar() -> Double? {
        guard !items.isEmpty else {
            report([:])
            return nil
        }
        // With a mouse button down, an icon may be on its way to another place.
        guard NSEvent.pressedMouseButtons == 0, let plan = plan() else { return 3 }
        // One look can catch icons while they move, so a second one has to agree.
        guard plan == lastPlan else {
            lastPlan = plan
            return 0.5
        }
        report(plan.missing)
        seen = plan.seen
        if places.current != plan.places { places.current = plan.places }
        guard !plan.moves.isEmpty else { return 3 }
        // Not back in view a few seconds later, only to be taken back once more.
        if plan.makesRoom { pausedUntil = Date().addingTimeInterval(600) }
        for (widget, position) in plan.moves.sorted(by: { $0.value > $1.value }) { move(widget, to: position) }
        // Soon, to have seen the widgets in their new places before the user moves one.
        return 0.5
    }

    /// AppKit reads the saved position again when the autosave name is set, and moves the item.
    private func move(_ widget: MenuBarWidget, to position: Double) {
        if popoverWidget == widget { closePanel() }
        places.setPosition(position, of: widget)
        items[widget]?.autosaveName = MenuBarPlaces.autosaveName(widget)
    }

    private func report(_ missing: [MenuBarWidget: MenuBarAbsence]) {
        if state.missingMenuBarWidgets != missing { state.missingMenuBarWidgets = missing }
    }

    /// What to do about the widgets now, or nil while the menu bar is out of sight.
    private func plan() -> MenuBarPlan? {
        let displays = NSScreen.screens.map { MenuBarDisplay(frame: $0.frame, notch: Self.notch(of: $0)) }
        let windows = Self.statusBarWindows(on: displays)
        let bar = MenuBarIcon.bar(with: items.compactMapValues { $0.button?.window?.frame }, among: windows, displays: displays.map(\.frame))
        // Some icons are always drawn, unless the whole menu bar isn't. macOS 27 is said to have no
        // window per icon; then there's nothing to go by either.
        let drawn = bar.first(where: \.isDrawn)
        guard windows.contains(where: { $0.isDrawn && $0.width < 500 }), bar.isEmpty || drawn != nil,
              let display = displays.first(where: { drawn.map($0.shows) ?? true }) else { return nil }
        let sharing = NSScreen.screensHaveSeparateSpaces ? displays : [display]
        return MenuBarPlan(for: Set(items.keys), in: bar, on: display, room: sharing.map(\.room).min() ?? display.room,
                           places: places.current, saved: items.keys.reduce(into: [:]) { $0[$1] = places.position(of: $1) },
                           kept: places.kept, last: seen, mayPlace: Date() >= pausedUntil)
    }

    private static func notch(of screen: NSScreen) -> CGFloat? {
        screen.auxiliaryTopRightArea.map { screen.frame.contains($0.origin) ? $0.minX : screen.frame.minX + $0.minX }
    }

    /// The windows at status bar level at the top of a display, whether they're drawn or not. The
    /// list takes about 2.5 ms.
    private static func statusBarWindows(on displays: [MenuBarDisplay]) -> [MenuBarIcon] {
        let level = Int(CGWindowLevelForKey(.statusWindow))
        let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == level, let id = info[kCGWindowNumber as String] as? Int,
                  let owner = info[kCGWindowOwnerPID as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.height > 10 else { return nil }
            // The list counts y down from the top of the first display. AppKit counts it up.
            let top = (displays.first?.frame.maxY ?? 0) - frame.minY
            guard displays.contains(where: { abs($0.frame.maxY - top) <= 2 }) else { return nil }
            return MenuBarIcon(id: id, owner: owner, x: frame.minX, width: frame.width, top: top,
                               isDrawn: info[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }

    // MARK: Panel

    @objc private func togglePanel(_ sender: NSStatusBarButton) {
        guard let widget = items.first(where: { $0.value.button === sender })?.key else { return }
        if popoverWidget == widget {
            closePanel()
            return
        }
        if let last = lastClosed, last.widget == widget, Date().timeIntervalSince(last.time) < 0.3 { return }
        closePanel()

        let panel = MenuBarPanel(widget: widget) { [weak self] in self?.closePanel() }.environment(state)
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = host
        popover.appearance = state.preferences.appearance.nsAppearance
        popover.delegate = self
        self.popover = popover
        popoverWidget = widget
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        sender.highlight(true)
    }

    private func closePanel() {
        guard let popover else { return }
        self.popover = nil
        if let widget = popoverWidget {
            items[widget]?.button?.highlight(false)
            lastClosed = (widget, Date())
        }
        popoverWidget = nil
        popover.performClose(nil)
    }

    /// Closed by a click elsewhere.
    func popoverDidClose(_ notification: Notification) {
        if (notification.object as? NSPopover) === popover { closePanel() }
    }
}
