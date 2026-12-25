import AppKit
import Observation
import SwiftUI

/// Boxtop's widgets in the menu bar (Settings → Menu Bar): one status item per widget that's on,
/// redrawn after every sample, each opening its panel in a popover. These are plain AppKit status
/// items: with SwiftUI's MenuBarExtra, six widgets cost about 4–5% of a core more, whatever they drew.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private unowned let state: AppState
    private var items: [MenuBarWidget: NSStatusItem] = [:]
    private var removals: [MenuBarWidget: NSKeyValueObservation] = [:]
    private var hidden: Set<MenuBarWidget> = []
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
        let positioned = Set(items.keys.filter { Self.savedPosition(of: $0) != nil })
        let placed = MenuBarWidget.placement(shown: shown, inMenuBar: Set(items.keys), positioned: positioned)
        placed.forEach(remove)
        placed.forEach(add)
        for (widget, item) in items {
            item.button?.image = MenuBarImage.render(state.menuBarReading(widget))
        }
        noteHiddenWidgets()
    }

    /// Tells Settings which widgets are on but not drawn in the menu bar, for example because a
    /// menu bar manager such as Ice hides them. Checked after every sample, since other apps' icons
    /// come and go; the window list takes under 1 ms.
    private func noteHiddenWidgets() {
        var now = Set<MenuBarWidget>()
        if !items.isEmpty {
            let drawn = Self.drawnStatusBarWindows()
            for (widget, item) in items {
                guard let window = item.button?.window, window.frame.width > 0 else { continue }
                if !MenuBarWidget.isDrawn(window.frame, among: drawn) { now.insert(widget) }
            }
        }
        guard now != hidden else { return }
        hidden = now
        state.hiddenMenuBarWidgets = now
    }

    /// Frames of the status bar windows the window server has on screen, in global coordinates,
    /// whose x and widths match AppKit's.
    private static func drawnStatusBarWindows() -> [CGRect] {
        let level = Int(CGWindowLevelForKey(.statusWindow))
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == level,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
    }

    private func add(_ widget: MenuBarWidget) {
        // Back where it was, if it was moved and then turned off. macOS reads this for new items.
        if let position = keptPositions.removeValue(forKey: widget.rawValue), Self.savedPosition(of: widget) == nil {
            UserDefaults.standard.set(position, forKey: Self.positionKey(widget))
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.autosaveName(widget)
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

    /// Takes a widget out but keeps the position macOS saved for it, so that it goes back there
    /// when it's turned on again. Removing (or hiding) a status item erases the saved position, and
    /// not right away: writing it back here didn't last.
    private func remove(_ widget: MenuBarWidget) {
        guard let item = items.removeValue(forKey: widget) else { return }
        removals[widget] = nil
        if popoverWidget == widget { closePanel() }
        if let position = Self.savedPosition(of: widget) { keptPositions[widget.rawValue] = position }
        NSStatusBar.system.removeStatusItem(item)
    }

    /// Positions of the widgets that are off, by widget.
    private var keptPositions: [String: Any] {
        get { UserDefaults.standard.dictionary(forKey: "menuBarPositions") ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "menuBarPositions") }
    }

    private static func autosaveName(_ widget: MenuBarWidget) -> String { "Boxtop.\(widget.rawValue)" }

    /// Where AppKit saves an item's position once it has been moved. Not documented: if a future
    /// macOS renames it, widgets only lose their place when they're turned off.
    private static func positionKey(_ widget: MenuBarWidget) -> String {
        "NSStatusItem Preferred Position " + autosaveName(widget)
    }

    private static func savedPosition(of widget: MenuBarWidget) -> Any? {
        UserDefaults.standard.object(forKey: positionKey(widget))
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
