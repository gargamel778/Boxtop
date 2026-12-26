import Foundation

/// A live widget Boxtop can put in the menu bar (Settings → Menu Bar).
enum MenuBarWidget: String, CaseIterable, Identifiable, Sendable {
    case cpu, gpu, memory, disk, network, power, temperature
    var id: String { rawValue }
    /// Its place in the list, from 0.
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .disk: "Disk"
        case .network: "Network"
        case .power: "Power"
        case .temperature: "Temperature"
        }
    }

    /// The widget's glyph: the pane's symbol. On a Mac with a battery, Power draws the battery
    /// instead (`BatterySample.symbol`), which also shows the charge and charging.
    var symbol: String {
        switch self {
        case .cpu: PaneKind.cpu.symbol
        case .gpu: PaneKind.gpu.symbol
        case .memory: PaneKind.mem.symbol
        case .disk: PaneKind.disks.symbol
        case .network: PaneKind.net.symbol
        case .power: "bolt.fill"
        case .temperature: "thermometer.medium"
        }
    }
}

extension MenuBarWidget {
    /// The widgets to take out of the menu bar and add back, in this order, so that Boxtop's
    /// widgets read in list order from the right, CPU rightmost: macOS adds each new status item
    /// left of all the others. Those in `staying` have a place of their own (`MenuBarPlaces.stays`).
    static func placement(shown: Set<MenuBarWidget>, inMenuBar: Set<MenuBarWidget>,
                          staying: Set<MenuBarWidget>) -> [MenuBarWidget] {
        guard let first = allCases.firstIndex(where: { shown.contains($0) && !inMenuBar.contains($0) }) else { return [] }
        return allCases[first...].filter { shown.contains($0) && !(inMenuBar.contains($0) && staying.contains($0)) }
    }
}

/// What a widget draws, left to right: a glyph, a small graph and the current value.
struct MenuBarParts: OptionSet, Sendable, Hashable {
    let rawValue: Int
    static let glyph = MenuBarParts(rawValue: 1 << 0)
    static let graph = MenuBarParts(rawValue: 1 << 1)
    static let value = MenuBarParts(rawValue: 1 << 2)
    static let all: MenuBarParts = [.glyph, .graph, .value]
}

/// What one widget draws for one update, built from the monitor's histories (`AppState.menuBarReading`)
/// and drawn by `MenuBarImage`.
struct MenuBarReading: Equatable, Sendable {
    enum Graph: Equatable, Sendable {
        /// Bars up from the bottom, 0...1, newest last.
        case bars([Double])
        /// Download bars up from the middle and upload bars down, 0...1, newest last.
        case mirrored([Double], [Double])
    }

    var glyph: String?
    var graph: Graph?
    /// One line, or two stacked (Network: download over upload). Empty when the value is off.
    var lines: [String] = []
    /// The widest text `lines` can hold, so the widget keeps its width as the value changes and
    /// the menu bar items next to it don't shift every update.
    var widthTemplate = "100%"
    /// What VoiceOver says for the widget, with its value even when the value isn't drawn.
    var accessibilityLabel = ""

    /// Bars in a widget's graph: the last 24 updates.
    static let graphLength = 24

    /// The last `graphLength` values as fractions of `scale`, clamped to 0...1.
    static func fractions(_ values: [Double], of scale: Double) -> [Double] {
        guard scale.isFinite, scale > 0 else { return [] }
        return values.suffix(graphLength).map { $0.isFinite ? min(1, max(0, $0 / scale)) : 0 }
    }

    /// A graph scale for rates and watts: the largest value the graph shows, but at least
    /// `floor`, so an idle line stays low instead of filling the graph.
    static func scale(_ series: [Double]..., floor: Double) -> Double {
        series.flatMap { $0.suffix(graphLength) }.filter(\.isFinite).reduce(floor, max)
    }

    /// Whole percents, which keep the widget's width steady ("7%", "42%", "100%").
    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value.isFinite ? min(100, max(0, value)) : 0)
    }
}
