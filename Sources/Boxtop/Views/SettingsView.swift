import AppKit
import SwiftUI

enum SettingsTab: Hashable {
    case general, appearance, panes, processes, menuBar
}

struct SettingsView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.settingsTab) {
            Tab("General", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("Appearance", systemImage: "paintpalette", value: .appearance) { AppearanceSettings() }
            Tab("Panes", systemImage: "rectangle.3.group", value: .panes) { PaneSettings() }
            Tab("Processes", systemImage: "list.bullet.rectangle", value: .processes) { ProcessSettings() }
            Tab("Menu Bar", systemImage: "menubar.rectangle", value: .menuBar) { MenuBarSettings() }
        }
        .frame(width: 560, height: 580)
        .preferredColorScheme(app.preferences.appearance.colorScheme)
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.preferences
        Form {
            Section("Updates") {
                LabeledContent("Update interval") {
                    HStack {
                        Slider(value: Binding(get: { prefs.updateInterval }, set: { app.setInterval($0) }),
                               in: 0.25...10, step: 0.25)
                        Text("\(Int(prefs.updateInterval * 1000)) ms")
                            .monospacedDigit()
                            .frame(width: 70, alignment: .trailing)
                    }
                }
                Toggle("Pause updates", isOn: Binding(get: { app.isPaused }, set: { app.isPaused = $0 }))
            }
            Section("Units") {
                Picker("Temperature", selection: $prefs.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Network speeds in bits per second", isOn: $prefs.networkInBits)
            }
            Section("Privacy") {
                Toggle("Screenshot mode", isOn: Binding(get: { prefs.screenshotMode }, set: { app.setScreenshotMode($0) }))
                Text("Hides your Mac’s name, your user name, network addresses, other volumes and third-party processes, so the window can be captured and shared.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// One row per widget: whether it's in the menu bar, and which of its glyph, graph and value it draws.
private struct MenuBarSettings: View {
    @Environment(AppState.self) private var app

    private static let parts: [(title: String, part: MenuBarParts)] = [("Glyph", .glyph), ("Graph", .graph), ("Value", .value)]
    /// macOS 26 can keep an app's icons out of the menu bar itself.
    private static let systemHint = if #available(macOS 26, *) {
        " Also check that Boxtop is allowed in System Settings → Menu Bar."
    } else {
        ""
    }

    var body: some View {
        let prefs = app.preferences
        Form {
            Section("Menu bar widgets") {
                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 9) {
                    GridRow {
                        Text("Show")
                        ForEach(Self.parts, id: \.title) { Text($0.title).gridColumnAlignment(.center) }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    ForEach(MenuBarWidget.allCases) { widget in
                        let shown = prefs.menuBarWidgets.contains(widget)
                        let parts = prefs.parts(for: widget)
                        GridRow {
                            Toggle(isOn: Binding(get: { shown }, set: { prefs.setMenuBar(widget, shown: $0) })) {
                                Label {
                                    HStack(spacing: 5) {
                                        Text(widget.title)
                                        if shown, let absence = app.missingMenuBarWidgets[widget] {
                                            Image(systemName: "eye.slash")
                                                .foregroundStyle(.secondary)
                                                .help(absence == .putAway
                                                    ? "You moved it to a hidden section of the menu bar. To bring it back, show that section, then hold ⌘ and drag the widget into view."
                                                    : "On, but not shown in the menu bar.")
                                        }
                                    }
                                } icon: {
                                    Image(systemName: widget.symbol)
                                }
                            }
                            // A widget that's on can always be turned off, even where it has nothing to show.
                            .disabled(!shown && unavailableReason(widget) != nil)
                            .help(unavailableReason(widget) ?? "")
                            ForEach(Self.parts, id: \.title) { item in
                                Toggle(item.title, isOn: Binding(get: { parts.contains(item.part) },
                                                                 set: { prefs.setMenuBar(widget, part: item.part, on: $0) }))
                                    .labelsHidden()
                                    // The last part stays on, so a widget never goes blank.
                                    .disabled(!shown || parts == item.part)
                            }
                        }
                    }
                }
                .toggleStyle(.checkbox)
            }
            let crowded = missing(.noRoom), hidden = missing(.hidden)
            if !crowded.isEmpty {
                // Also true while Boxtop waits before it tries again.
                note("\(ListFormatter.localizedString(byJoining: crowded.map(\.title))) didn’t fit beside your other menu bar icons. When there’s room again, Boxtop uses it within 10 minutes. To fit more, turn off the glyph, graph or value of some widgets.")
            }
            if !hidden.isEmpty {
                let one = hidden.count == 1
                note("\(ListFormatter.localizedString(byJoining: hidden.map(\.title))) \(one ? "is" : "are") on but not shown in the menu bar. A menu bar manager such as Ice or Bartender may be hiding \(one ? "it" : "them"). Show what it hides, then hold ⌘ and drag \(one ? "the widget" : "one of the widgets") into view.\(one ? "" : " Boxtop puts the others beside it.")\(Self.systemHint)")
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Values are percentages: CPU and GPU load, memory used, startup disk used and battery charge. Network shows download and upload speeds, Temperature the CPU temperature, and Power shows watts on a Mac without a battery.")
                    Text("Graphs show the last 24 updates. Disk graphs read and write activity, Power the power the Mac draws, and Temperature 30–100 °C.")
                    Text("Widgets go in right to left in list order, CPU rightmost. When a menu bar manager would hide a new one, it goes beside a widget that’s in view, while there’s room. Hold ⌘ and drag a widget to move it. Click one for details. While any widget is in the menu bar, closing the window keeps Boxtop running.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// The widgets that are on and aren't drawn for this reason.
    private func missing(_ reason: MenuBarAbsence) -> [MenuBarWidget] {
        MenuBarWidget.allCases.filter { app.preferences.menuBarWidgets.contains($0) && app.missingMenuBarWidgets[$0] == reason }
    }

    private func note(_ text: String) -> some View {
        Section {
            Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow) }
        }
    }

    /// Why `widget` can't show anything on this Mac, if it can't.
    private func unavailableReason(_ widget: MenuBarWidget) -> String? {
        switch widget {
        case .gpu:
            return app.monitor.hasGPU ? nil : "This Mac reports no GPU."
        case .power:
            guard let sample = app.monitor.latest else { return nil }
            return sample.battery == nil && sample.sensors.systemPower == nil
                ? "This Mac reports neither a battery nor its power draw." : nil
        case .temperature:
            return app.monitor.hasTemperatures ? nil : "This Mac reports no temperatures."
        case .cpu, .memory, .disk, .network:
            return nil
        }
    }
}

private struct AppearanceSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.preferences
        Form {
            Section("Window") {
                Picker("Appearance", selection: $prefs.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Text size") {
                    HStack {
                        Slider(value: $prefs.fontSize, in: 11...16, step: 0.5)
                        Text(String(format: "%.1f pt", prefs.fontSize)).monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
            }
            Section("Charts") {
                Picker("Chart style", selection: $prefs.graphStyle) {
                    ForEach(GraphStyle.allCases) { Text($0.label).tag($0) }
                }
                Picker("Chart colors", selection: $prefs.chartColors) {
                    HStack {
                        PaletteSwatch(colors: [Palette.blue, Palette.coral, Palette.amber, Palette.violet, Palette.teal].map(\.color))
                        Text("Default")
                    }
                    .tag(Palette.standard.name)
                    Divider()
                    ForEach(app.themes) { theme in
                        HStack {
                            PaletteSwatch(colors: [theme.cpu.start, theme.cpu.mid ?? theme.cpu.start, theme.cpu.end ?? theme.cpu.start,
                                                   theme.download.rgb(at: 1), theme.used.rgb(at: 1)].map(\.color))
                            Text(theme.name)
                            if theme.source == .user { Text("user").font(.caption).foregroundStyle(.secondary) }
                        }
                        .tag(theme.name)
                    }
                }
                HStack {
                    Text("Use any btop theme for chart colors. Themes in ~/.config/btop/themes are picked up automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reload") { app.reloadThemes() }
                    Button("Open Folder") { openThemeFolder() }
                }
            }
            Section("Dock Icon") {
                Picker("Dock icon shows", selection: $prefs.dockIconMode) {
                    ForEach(DockIconMode.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Show current value", isOn: $prefs.dockIconShowValue)
                    .disabled(prefs.dockIconMode == .appIcon)
                Toggle("Use chart colors", isOn: $prefs.dockIconThemeColors)
                    .disabled(prefs.dockIconMode == .appIcon)
                Text("You can also right-click Boxtop’s Dock icon to switch.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func openThemeFolder() {
        guard let dir = ThemeStore.userThemeDirectories.first(where: { FileManager.default.fileExists(atPath: $0.path) })
                ?? ThemeStore.userThemeDirectories.last else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}

private struct PaletteSwatch: View {
    let colors: [Color]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                Rectangle().fill(color).frame(width: 9, height: 12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.separator))
    }
}

private struct PaneSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.preferences
        Form {
            Section("Panes") {
                ForEach(PaneKind.allCases) { pane in
                    Toggle(isOn: Binding(get: { app.layout.isVisible(pane) }, set: { app.layout.setVisible(pane, $0) })) {
                        Label("\(pane.menuTitle)  ⌘\(pane.hotkey)", systemImage: pane.symbol)
                    }
                }
            }
            Section("Layout") {
                Toggle("Lock layout", isOn: Binding(get: { app.layout.locked }, set: { app.layout.locked = $0 }))
                LabeledContent("Preset") {
                    Menu("Apply…") {
                        ForEach(LayoutPreset.allCases) { preset in
                            Button(preset.label) { app.layout.apply(preset) }
                        }
                    }
                    .fixedSize()
                }
                Text("Drag a pane by its title to move it, drag the gaps between panes to resize, double-click a title to maximize.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("CPU") {
                Toggle("Show temperatures", isOn: $prefs.showTemperatures)
                    .disabled(!app.monitor.hasTemperatures)
                Toggle("Show battery", isOn: $prefs.showBattery)
            }
            Section("Memory & Disks") {
                Toggle("Show swap", isOn: $prefs.showSwap)
                Toggle("Include hidden system volumes", isOn: Binding(get: { prefs.showHiddenDisks },
                                                                       set: { app.setShowHiddenDisks($0) }))
            }
            Section("Network") {
                Toggle("Same scale for upload and download", isOn: $prefs.networkSyncScale)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ProcessSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var prefs = app.preferences
        Form {
            Section("Process list") {
                Picker("Show", selection: $prefs.processScope) {
                    ForEach(ProcessScope.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Tree view (group by parent process)", isOn: $prefs.processTree)
                Toggle("% CPU per core (100% = one core)", isOn: $prefs.processPerCore)
                Text("Right-click the table header to show, hide or reorder columns.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Signals") {
                Toggle("Confirm before sending terminating signals", isOn: $prefs.confirmSignals)
            }
            Section("Keyboard") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 3) {
                    shortcut("⌘F", "Search processes")
                    shortcut("⌘I", "Show or hide process details")
                    shortcut("⌫ · ⌘⌫", "Quit the selected process")
                    shortcut("⌥⌘⌫", "Force quit")
                    shortcut("⌘T", "Tree view")
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
    }

    private func shortcut(_ keys: String, _ action: String) -> some View {
        GridRow {
            Text(keys).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
            Text(action)
        }
    }
}
