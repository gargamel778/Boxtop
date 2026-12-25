import AppKit
import SwiftUI

// MARK: - Readings

extension AppState {
    /// The GPU pane's GPU, or the first one.
    var selectedGPU: GPUSample? {
        let gpus = monitor.latest?.gpus ?? []
        return gpus.first { $0.id == preferences.gpu } ?? gpus.first
    }

    /// The interface the Network pane follows: the chosen one, or the one with the default route.
    var selectedInterface: String? {
        preferences.networkInterface.isEmpty ? monitor.latest?.primaryInterface : preferences.networkInterface
    }

    /// What `widget` draws in the menu bar now. Values are percentages (Network: speeds;
    /// Temperature: the CPU's; Power on a Mac without a battery: watts). Disk graphs read and write
    /// activity, Power the watts drawn, Temperature 30–100 °C.
    func menuBarReading(_ widget: MenuBarWidget) -> MenuBarReading {
        let parts = preferences.parts(for: widget)
        var reading = MenuBarReading()
        if parts.contains(.glyph) { reading.glyph = widget.symbol }

        /// Sets the graph and value the widget draws, and what VoiceOver says for it.
        func show(_ graph: MenuBarReading.Graph, _ lines: [String], spoken: String? = nil) {
            if parts.contains(.graph) { reading.graph = graph }
            if parts.contains(.value) { reading.lines = lines }
            reading.accessibilityLabel = widget.title + ", " + (spoken ?? lines.joined(separator: ", "))
        }
        func percentages(_ history: History?, spokenSuffix: String = "") {
            let value = history.map { MenuBarReading.percent($0.last) } ?? "–"
            show(.bars(MenuBarReading.fractions(history?.values ?? [], of: 100)), [value], spoken: value + spokenSuffix)
        }

        switch widget {
        case .cpu:
            percentages(monitor.cpuTotal)
        case .gpu:
            percentages(selectedGPU.flatMap { monitor.gpuUtilization[$0.id] })
        case .memory:
            percentages(monitor.memUsed, spokenSuffix: " used")
        case .disk:
            let activity = monitor.diskActivity["/"]?.values ?? []
            let used = monitor.latest?.disks.first { $0.mountPoint == "/" }.map { MenuBarReading.percent($0.usedPercent) } ?? "–"
            show(.bars(MenuBarReading.fractions(activity, of: MenuBarReading.scale(activity, floor: 1_000_000))),
                 [used], spoken: used + " used")
        case .network:
            let history = selectedInterface.flatMap { monitor.net[$0] } ?? NetHistory()
            let rx = history.rx.values, tx = history.tx.values
            let scale = MenuBarReading.scale(rx, tx, floor: 10_000)
            let bits = preferences.networkInBits
            let down = Fmt.compactRate(history.rx.last, bits: bits), up = Fmt.compactRate(history.tx.last, bits: bits)
            show(.mirrored(MenuBarReading.fractions(rx, of: scale), MenuBarReading.fractions(tx, of: scale)),
                 ["↓ " + down, "↑ " + up], spoken: "download \(down), upload \(up)")
            reading.widthTemplate = bits ? "↓ 888 Mbps" : "↓ 888 MB/s"
        case .power:
            let battery = monitor.latest?.battery
            if parts.contains(.glyph), let battery { reading.glyph = battery.symbol }
            let watts = monitor.systemPower
            let graph = MenuBarReading.Graph.bars(watts.isEmpty
                ? MenuBarReading.fractions(monitor.batteryLevel.values, of: 100)
                : MenuBarReading.fractions(watts.values, of: MenuBarReading.scale(watts.values, floor: 20)))
            if let battery {
                let charge = MenuBarReading.percent(battery.percent)
                show(graph, [charge], spoken: "battery \(charge), \(battery.stateLabel)")
            } else {
                show(graph, [watts.isEmpty ? "–" : String(format: "%.0f W", watts.last)])
                reading.widthTemplate = "888 W"
            }
        case .temperature:
            let history = monitor.cpuTemperature
            let unit = preferences.temperatureUnit
            let value = history.isEmpty ? "–" : unit.format(history.last)
            // 30 °C at the bottom, 100 °C at the top: a Mac's normal range fills the graph.
            show(.bars(MenuBarReading.fractions(history.values.map { $0 - 30 }, of: 70)), [value], spoken: "CPU " + value)
            reading.widthTemplate = unit.format(105)
        }
        return reading
    }
}

// MARK: - Drawing

/// Draws a widget as a template image, so the menu bar tints it for light and dark menu bars and
/// for the highlighted state, like its own icons. Left to right: glyph, graph, value.
enum MenuBarImage {
    static let height: CGFloat = 18
    static let graphWidth: CGFloat = 26

    static func render(_ reading: MenuBarReading) -> NSImage {
        let stacked = reading.lines.count > 1
        let font = NSFont.monospacedDigitSystemFont(ofSize: stacked ? 9 : 11, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let glyph = reading.glyph.flatMap { name in
            NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        }
        // The value's box fits the widest text it can show, so the widget keeps its width.
        let textWidth = reading.lines.isEmpty ? 0 : ceil(([reading.widthTemplate] + reading.lines)
            .map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0)

        var x: CGFloat = 0
        var glyphRect = NSRect.zero, graphRect = NSRect.zero
        if let glyph {
            glyphRect = NSRect(x: 0, y: ((height - glyph.size.height) / 2).rounded(),
                               width: glyph.size.width, height: glyph.size.height)
            x = ceil(glyph.size.width)
        }
        if reading.graph != nil {
            if x > 0 { x += 3 }
            graphRect = NSRect(x: x, y: 3, width: graphWidth, height: 12)
            x += graphWidth
        }
        if textWidth > 0, x > 0 { x += 4 }
        let textRight = x + textWidth

        let image = NSImage(size: NSSize(width: max(1, textRight), height: height), flipped: false) { _ in
            glyph?.draw(in: glyphRect)
            if let graph = reading.graph { drawGraph(graph, in: graphRect) }
            drawLines(reading.lines, right: textRight, font: font, attributes: attributes)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = reading.accessibilityLabel
        return image
    }

    /// btop-style bars in a rounded frame, newest at the right.
    private static func drawGraph(_ graph: MenuBarReading.Graph, in rect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setStroke()
        let frame = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
        frame.lineWidth = 1
        frame.stroke()

        NSColor.black.setFill()
        let inner = rect.insetBy(dx: 1, dy: 1)
        let barWidth = inner.width / CGFloat(MenuBarReading.graphLength)
        func bars(_ values: [Double], from baseline: CGFloat, height: CGFloat, downward: Bool) {
            let start = inner.maxX - CGFloat(values.count) * barWidth
            for (i, value) in values.enumerated() {
                let h = max(0.5, CGFloat(value) * height)
                NSRect(x: start + CGFloat(i) * barWidth, y: downward ? baseline - h : baseline,
                       width: barWidth, height: h).fill()
            }
        }
        switch graph {
        case let .bars(values):
            bars(values, from: inner.minY, height: inner.height, downward: false)
        case let .mirrored(download, upload):
            bars(download, from: inner.midY, height: inner.height / 2, downward: false)
            bars(upload, from: inner.midY, height: inner.height / 2, downward: true)
        }
    }

    /// Right-aligned text: one line centered, or two stacked (download over upload).
    private static func drawLines(_ lines: [String], right: CGFloat, font: NSFont,
                                  attributes: [NSAttributedString.Key: Any]) {
        if lines.count > 1 {
            for (line, baseline) in zip(lines, [10.4, 2.0] as [CGFloat]) {
                let text = line as NSString
                text.draw(at: NSPoint(x: right - text.size(withAttributes: attributes).width, y: baseline + font.descender),
                          withAttributes: attributes)
            }
        } else if let line = lines.first {
            let text = line as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: right - size.width, y: (height - size.height) / 2), withAttributes: attributes)
        }
    }
}

// MARK: - Panel

/// What a widget opens, in a popover: its details, the top processes where they relate, and
/// buttons to open Boxtop, change the menu bar widgets, or quit.
struct MenuBarPanel: View {
    @Environment(AppState.self) private var app
    let widget: MenuBarWidget
    /// Closes the popover.
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            details
            processes
            Divider()
            HStack {
                Button("Open Boxtop") {
                    close()
                    app.showMainWindow()
                }
                Spacer()
                Button("Settings…") {
                    close()
                    app.showSettings(.menuBar)
                }
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.primaryText)
        .environment(\.graphStyle, app.preferences.graphStyle)
        // `Meta` never shrinks, so each row has to fit its widest values (MenuBarPanelTests).
        .frame(width: 292, alignment: .leading)
        .padding(14)
    }

    @ViewBuilder private var details: some View {
        let monitor = app.monitor
        let sample = monitor.latest
        let palette = app.palette
        switch widget {
        case .cpu:
            header("CPU", monitor.cpuInfo.model, Fmt.percent(monitor.cpuTotal.last))
            chart(monitor.cpuTotal.values, gradient: palette.cpu)
            if let cpu = sample?.cpu {
                HStack(spacing: 12) {
                    Meta(text: "User " + Fmt.percent(cpu.user))
                    Meta(text: "System " + Fmt.percent(cpu.system))
                }
                // On its own line: with two-digit loads it doesn't fit beside the others.
                Meta(text: "Load average " + cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: "  "))
            }
        case .gpu:
            let gpu = app.selectedGPU
            header("GPU", gpu?.name, gpu?.utilization.map { Fmt.percent($0) })
            chart(gpu.flatMap { monitor.gpuUtilization[$0.id]?.values } ?? [], gradient: palette.gpu)
            if let gpu {
                HStack(spacing: 12) {
                    if let mhz = gpu.frequencyMHz { Meta(symbol: "speedometer", text: Fmt.frequency(mhz: mhz)) }
                    if let watts = gpu.powerWatts { Meta(symbol: "bolt", text: String(format: "%.1f W", watts)) }
                    if let celsius = gpu.temperature {
                        Meta(symbol: "thermometer.medium", text: app.preferences.temperatureUnit.format(celsius))
                    }
                }
            }
        case .memory:
            if let mem = sample?.memory {
                let total = Double(max(1, mem.total))
                header("Memory", "\(Fmt.memory(mem.used)) of \(Fmt.memory(mem.total))", Fmt.percent(monitor.memUsed.last))
                chart(monitor.memUsed.values, gradient: Gradient(colors: [palette.memApp, palette.memApp]))
                CapacityBar(segments: [(Double(mem.app) / total, palette.memApp), (Double(mem.wired) / total, palette.memWired),
                                       (Double(mem.compressed) / total, palette.memCompressed)], height: 7)
                VStack(spacing: 4) {
                    LegendItem(color: palette.memApp, label: "App", value: Fmt.memory(mem.app))
                    LegendItem(color: palette.memWired, label: "Wired", value: Fmt.memory(mem.wired))
                    LegendItem(color: palette.memCompressed, label: "Compressed", value: Fmt.memory(mem.compressed))
                }
                HStack(spacing: 12) {
                    Meta(text: "Pressure: " + mem.pressure.label)
                    Spacer()
                    if mem.swapTotal > 0 { Meta(text: "Swap " + Fmt.memory(mem.swapUsed)) }
                }
            }
        case .disk:
            let root = sample?.disks.first { $0.mountPoint == "/" }
            let activity = monitor.diskActivity["/"]?.values ?? []
            header("Disk", root?.name, root.map { Fmt.percent($0.usedPercent) })
            chart(activity, scale: max(1_000_000, activity.max() ?? 0), gradient: Gradient(colors: [palette.read, palette.read]))
            if let root {
                CapacityBar(segments: [(root.usedPercent / 100, palette.usage.color(at: max(0, root.usedPercent - 50) / 50))],
                            height: 7)
                Meta(text: "\(Fmt.size(root.free)) free of \(Fmt.size(root.total))")
                HStack(spacing: 12) {
                    Meta(symbol: "arrow.down", text: Fmt.rate(root.readRate ?? 0, bits: false), color: palette.read)
                        .help("Read")
                    Meta(symbol: "arrow.up", text: Fmt.rate(root.writeRate ?? 0, bits: false), color: palette.write)
                        .help("Write")
                }
            }
        case .network:
            let name = app.selectedInterface
            let history = name.flatMap { monitor.net[$0] } ?? NetHistory()
            let iface = sample?.network.first { $0.name == name }
            let bits = app.preferences.networkInBits
            let scale = max(10_000, history.rx.values.max() ?? 0, history.tx.values.max() ?? 0)
            header("Network", name.map { InterfaceNames.name($0) }, nil)
            Card(padding: 8, fill: false) {
                VStack(spacing: 0) {
                    GraphView(values: history.rx.values, maxValue: scale, gradient: palette.download, style: .line, pitch: 2.5)
                        .frame(height: 28)
                    GraphView(values: history.tx.values, maxValue: scale, gradient: palette.upload, style: .line,
                              inverted: true, pitch: 2.5)
                        .frame(height: 28)
                }
            }
            HStack(spacing: 12) {
                Meta(symbol: "arrow.down", text: Fmt.rate(iface?.rxRate ?? 0, bits: bits), color: Palette.tint(palette.download))
                Meta(symbol: "arrow.up", text: Fmt.rate(iface?.txRate ?? 0, bits: bits), color: Palette.tint(palette.upload))
            }
            if let ip = iface?.ipv4 { Meta(text: ip) }
        case .power:
            let battery = sample?.battery
            let watts = monitor.systemPower
            header(battery == nil ? "Power" : "Battery", battery?.stateLabel,
                   battery.map { Fmt.percent($0.percent) } ?? (watts.isEmpty ? nil : String(format: "%.0f W", watts.last)))
            if !watts.isEmpty {
                chart(watts.values, scale: max(20, watts.values.max() ?? 0),
                      gradient: Gradient(colors: [Palette.amber.color, Palette.amber.color]))
            } else if battery != nil {
                chart(monitor.batteryLevel.values, gradient: Gradient(colors: [Palette.green.color, Palette.green.color]))
            }
            HStack(spacing: 12) {
                if !watts.isEmpty {
                    Meta(symbol: "bolt", text: String(format: "%.1f W", watts.last)).help("Power the Mac draws")
                }
                Spacer()
                if let battery, let minutes = battery.minutesRemaining {
                    Meta(symbol: "clock", text: Fmt.minutes(minutes) + (battery.isCharging ? " to full" : " left"))
                }
            }
        case .temperature:
            let unit = app.preferences.temperatureUnit
            let history = monitor.cpuTemperature
            let sensors = sample?.sensors
            header("Temperature", "CPU", history.isEmpty ? nil : unit.format(history.last))
            chart(history.values, scale: max(100, history.values.max() ?? 0), gradient: palette.temperature.gradient)
            HStack(spacing: 12) {
                if let hottest = sensors?.cpuCores.max() {
                    Meta(symbol: PaneKind.cpu.symbol, text: "Hottest core " + unit.format(hottest))
                }
                if let gpu = sensors?.gpu {
                    Meta(symbol: PaneKind.gpu.symbol, text: "GPU " + unit.format(gpu))
                }
            }
            if let fans = sensors?.fans, !fans.isEmpty {
                Meta(symbol: "fan", text: fans.map { Fmt.count(Int($0.rpm)) }.joined(separator: " / ") + " rpm")
            }
        }
    }

    @ViewBuilder private var processes: some View {
        let all = app.monitor.latest?.processes ?? []
        switch widget {
        case .cpu, .power, .temperature:
            processList("Top Processes", all.sorted { $0.cpuPerCore > $1.cpuPerCore }.prefix(5)) {
                String(format: "%.1f%%", app.displayCPU($0.cpuPerCore))
            }
        case .memory:
            processList("Top Processes by Memory", all.sorted { $0.residentBytes > $1.residentBytes }.prefix(5)) {
                Fmt.memory($0.residentBytes)
            }
        case .gpu, .disk, .network:
            EmptyView()
        }
    }

    private func header(_ title: String, _ detail: String?, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Color.secondaryText)
            if let detail { Text(detail).foregroundStyle(Color.tertiaryText).lineLimit(1) }
            Spacer()
            if let value {
                Text(value)
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
    }

    private func chart(_ values: [Double], scale: Double = 100, gradient: Gradient) -> some View {
        Card(padding: 8, fill: false) {
            GraphView(values: values, maxValue: scale, gradient: gradient, style: .line, pitch: 2.5, gridLines: true)
                .frame(height: 56)
        }
    }

    private func processList(_ title: String, _ top: ArraySlice<ProcessSample>,
                             value: @escaping (ProcessSample) -> String) -> some View {
        Group {
            Divider()
            Text(title).foregroundStyle(Color.secondaryText)
            VStack(spacing: 6) {
                ForEach(Array(top)) { p in
                    HStack(spacing: 8) {
                        Image(nsImage: IconCache.shared.icon(pid: p.pid, path: p.path)).resizable().frame(width: 16, height: 16)
                        Text(RunningApps.shared.name(p.pid, path: p.path, fallback: p.name)).lineLimit(1)
                        Spacer()
                        Text(value(p))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondaryText)
                    }
                }
            }
        }
    }
}
