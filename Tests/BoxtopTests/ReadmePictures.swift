import AppKit
import SwiftUI
import Testing
@testable import Boxtop

private let folder = ProcessInfo.processInfo.environment["README_PNG_DIR"]

/// Draws the README's menu bar pictures with the app's own views and made-up values. From the Mac
/// they're made on come only the names of its chip and of its first network port, and the icons of
/// Apple's apps. Taking those from macOS is why this is skipped unless asked for (CLAUDE.md,
/// "Tests and icons"): `README_PNG_DIR=docs swift test --filter ReadmePictures`
@MainActor
@Suite(.serialized, .enabled(if: folder != nil)) struct ReadmePictures {
    @Test func widgets() throws {
        let app = Self.app()
        // As in the menu bar: CPU rightmost.
        let widgets = Array(MenuBarWidget.allCases.reversed())
        let images = widgets.map { MenuBarImage.render(app.menuBarReading($0)) }
        try save("menu-bar-widgets", VStack(spacing: 10) {
            MenuBarStrip(images: images, dark: true)
            MenuBarStrip(images: images, dark: false)
            HStack(spacing: MenuBarStrip.spacing) {
                ForEach(widgets.indices, id: \.self) { i in
                    Text(widgets[i].title).frame(width: images[i].size.width)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
        }
        .padding(20))
    }

    @Test func panels() throws {
        let app = Self.app()
        func panel(_ widget: MenuBarWidget) -> some View {
            MenuBarPanel(widget: widget) {}
                .environment(app)
                .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.14)))
        }
        try save("menu-bar-panels", HStack(alignment: .top, spacing: 16) {
            panel(.cpu)
            panel(.memory)
            VStack(spacing: 16) {
                panel(.network)
                panel(.gpu)
            }
        }
        .padding(20))
    }

    /// Some widgets and parts turned on in Settings, and the menu bar that gives.
    @Test func settings() throws {
        // Preferences reads these like saved settings, but nothing is saved.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let parts: [MenuBarWidget: MenuBarParts] = [.cpu: .all, .memory: [.glyph, .value], .network: .value, .temperature: [.graph, .value]]
        UserDefaults.standard.setVolatileDomain([
            "menuBarWidgets": parts.keys.map(\.rawValue),
            "menuBarParts": Dictionary(uniqueKeysWithValues: parts.map { ($0.key.rawValue, $0.value.rawValue) }),
        ], forName: UserDefaults.argumentDomain)
        let app = Self.app()
        app.settingsTab = .menuBar
        let page = try draw(SettingsView().environment(app), part: NSRect(x: 0, y: 10, width: 560, height: 259))
        let shown = MenuBarWidget.allCases.reversed().filter(app.preferences.menuBarWidgets.contains)
        try save("menu-bar-settings", VStack(spacing: 14) {
            MenuBarStrip(images: shown.map { MenuBarImage.render(app.menuBarReading($0)) }, dark: true)
            Image(nsImage: page).clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding(20))
    }

    // MARK: Drawing

    private func save(_ name: String, _ content: some View) throws {
        let image = try draw(content.background(Color(red: 0.231, green: 0.239, blue: 0.271)))
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: #require(folder)).appendingPathComponent(name + ".png"))
    }

    /// The view, or `part` of it, in dark mode. The window is never shown, but without one SwiftUI
    /// draws text at one pixel per point. The settings page's tabs go to its toolbar, outside the picture.
    private func draw(_ content: some View, part: NSRect? = nil) throws -> NSImage {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        try #require(window.backingScaleFactor == 2, "The main display has to be a Retina display")
        let area = part ?? host.bounds
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: area))
        host.cacheDisplay(in: area, to: rep)
        let image = NSImage(size: area.size)
        image.addRepresentation(try #require(rep.converting(to: .sRGB, renderingIntent: .default)))
        return image
    }

    // MARK: Made-up values

    private static func app() -> AppState {
        let app = AppState()
        // AppState also reads this Mac in the background. None of that may get into the pictures.
        app.isPaused = true
        for i in 0..<120 { app.monitor.apply(sample(i, on: app.monitor.cpuInfo)) }
        return app
    }

    /// A reading that swings slowly and quickly around `middle`, with some noise.
    private static func wave(_ i: Int, _ seed: Double, around middle: Double, by swing: Double) -> Double {
        let t = Double(i)
        let noise = sin(t * 12.9898 + seed * 78.233) * 43758.5453
        return middle + swing * (0.5 * sin(t / 9 + seed) + 0.25 * sin(t / 2.3 + seed * 3) + 0.5 * (noise - noise.rounded(.down) - 0.5))
    }

    // In small typed steps: as one expression it could be too much for Xcode 26's type checker.
    private static func sample(_ i: Int, on mac: CPUInfo) -> SystemSample {
        let gb: Double = 1_073_741_824
        let load: Double = max(5, wave(i, 1, around: 27, by: 30))
        let cpu = CPUSample(total: load, user: load * 0.7, system: load * 0.3, loadAverage: [4.31, 3.87, 3.52])
        let fans = [FanReading(index: 0, rpm: 1_354), FanReading(index: 1, rpm: 1_470)]
        let watts: Double = max(6, wave(i, 4, around: 17, by: 14))
        let sensors = SensorSample(cpuPackage: wave(i, 3, around: 58, by: 14), cpuCores: [64], gpu: 52, fans: fans, systemPower: watts)

        let app: Double = wave(i, 2, around: 22.4, by: 1.2) * gb
        let wired: Double = 3.9 * gb, compressed: Double = 4.2 * gb
        var memory = MemorySample(total: UInt64(48 * gb), used: UInt64(app + wired + compressed))
        (memory.app, memory.wired, memory.compressed) = (UInt64(app), UInt64(wired), UInt64(compressed))
        (memory.swapTotal, memory.swapUsed) = (UInt64(2 * gb), UInt64(0.8 * gb))

        let read: Double = max(0, wave(i, 5, around: 14, by: 40)) * 1e6
        let written: Double = max(0, wave(i, 6, around: 5, by: 18)) * 1e6
        let disk = DiskSample(name: "Macintosh HD", mountPoint: "/", device: "", fsType: "apfs", isLocal: true,
                              total: 994_660_000_000, free: 517_220_000_000, readRate: read, writeRate: written)
        let down: Double = max(0.02, wave(i, 7, around: 3.4, by: 6)) * 1e6
        let up: Double = max(0.01, wave(i, 8, around: 0.9, by: 1.9)) * 1e6
        // An address that's reserved for documentation.
        let port = NetInterfaceSample(name: "en0", ipv4: "192.0.2.22", isUp: true, isLoopback: false, rxRate: down, txRate: up)
        let gpu = GPUSample(id: "gpu", name: mac.model, utilization: max(2, wave(i, 9, around: 18, by: 24)),
                            frequencyMHz: 1_120, powerWatts: 4.6, temperature: 52)
        let battery = BatterySample(percent: 82, isCharging: false, isOnAC: false, isCharged: false, minutesRemaining: 432)

        return SystemSample(timestamp: Date(timeIntervalSince1970: Double(i)), interval: 1, cpu: cpu, sensors: sensors, memory: memory,
                            disks: [disk], network: [port], primaryInterface: port.name, gpus: [gpu], battery: battery,
                            processes: processes(cores: mac.logicalCores))
    }

    private static func processes(cores: Int) -> [ProcessSample] {
        // Safari's own path: the icon of the link in /Applications has an arrow.
        let safari = "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
        let list: [(name: String, path: String, cpu: Double, megabytes: UInt64)] = [
            ("Xcode", "/Applications/Xcode.app/Contents/MacOS/Xcode", 9.4, 2_365),
            ("Safari", safari + "/Contents/MacOS/Safari", 4.7, 635),
            ("WindowServer", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", 2.2, 420),
            ("Music", "/System/Applications/Music.app/Contents/MacOS/Music", 1.3, 246),
            ("Photos", "/System/Applications/Photos.app/Contents/MacOS/Photos", 0.8, 891),
            ("Mail", "/System/Applications/Mail.app/Contents/MacOS/Mail", 0.4, 358),
        ]
        return list.enumerated().map { index, item in
            // The panels show the share of all cores.
            ProcessSample(pid: 9_990_000 + Int32(index), ppid: 1, name: item.name, command: "", path: item.path, user: "", uid: 501,
                          threads: 1, residentBytes: item.megabytes << 20, cpuPerCore: item.cpu * Double(cores), cpuLifetime: 0,
                          cpuTimeSeconds: 0, state: .running, nice: 0, startTime: Date(timeIntervalSince1970: 0))
        }
    }
}

/// A piece of a menu bar with Boxtop's widgets, tinted as the menu bar does it.
private struct MenuBarStrip: View {
    static let spacing: CGFloat = 16
    let images: [NSImage]
    let dark: Bool

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(images.indices, id: \.self) { i in
                Image(nsImage: images[i]).renderingMode(.template)
            }
        }
        .foregroundStyle(dark ? .white : .black)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Color(white: dark ? 0.11 : 0.94), in: RoundedRectangle(cornerRadius: 8))
    }
}
