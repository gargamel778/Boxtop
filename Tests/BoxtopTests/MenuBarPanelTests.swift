import AppKit
import SwiftUI
import Testing
@testable import Boxtop

/// Draws the menu bar panels with the widest values they can get. Set PANEL_PNG_DIR to a folder
/// to save the pictures.
@MainActor
@Suite struct MenuBarPanelTests {
    /// Every reading at its widest: a busy many-core Mac with several fans and fast disks and links.
    private static func extremeSample() -> SystemSample {
        let gb: UInt64 = 1 << 30
        let processes = (1...6).map { i in
            ProcessSample(pid: 9_990_000 + Int32(i), ppid: 1, name: "A Process With a Very Long Name That Has to Be Shortened \(i)",
                          command: "", path: "/usr/libexec/example\(i)", user: "user", uid: 501, threads: 1,
                          residentBytes: 999 * gb, cpuPerCore: 12_345.6, cpuLifetime: 0, cpuTimeSeconds: 0, state: .running,
                          nice: 0, startTime: Date(timeIntervalSince1970: 0))
        }
        return SystemSample(
            timestamp: Date(timeIntervalSince1970: 0), interval: 1,
            cpu: CPUSample(total: 100, user: 88.8, system: 9.9, loadAverage: [1234.56, 1234.56, 1234.56]),
            sensors: SensorSample(cpuPackage: 105, cpuCores: [105], gpu: 105,
                                  fans: (0..<4).map { FanReading(index: $0, rpm: 5_777) }, systemPower: 1_234.5),
            memory: MemorySample(total: 1_536 * gb, used: 1_234 * gb, wired: 234 * gb, compressed: 345 * gb, app: 655 * gb,
                                 swapTotal: 999 * gb, swapUsed: 888 * gb, pressure: .critical),
            disks: [DiskSample(name: "A Startup Disk With a Very Long Name", mountPoint: "/", device: "/dev/disk1", fsType: "apfs", isLocal: true,
                               total: 99_990_000_000_000, free: 88_880_000_000_000, readRate: 8_888_880_000, writeRate: 8_888_880_000)],
            network: [NetInterfaceSample(name: "en0", ipv4: "255.255.255.255", isUp: true, isLoopback: false,
                                         rxRate: 8_888_880_000, txRate: 8_888_880_000)],
            primaryInterface: "en0",
            gpus: [GPUSample(id: "gpu", name: "A Graphics Card With a Very Long Product Name", utilization: 100, frequencyMHz: 2_888,
                             powerWatts: 1_234.5, temperature: 105)],
            battery: BatterySample(percent: 100, isCharging: true, isOnAC: true, isCharged: false, minutesRemaining: 1_439),
            processes: processes)
    }

    /// Nothing may reach into the panel's 14 pt margins: a row that's too wide shifts the whole
    /// panel, and the popover cuts it off on both sides.
    @Test(arguments: MenuBarWidget.allCases) func nothingReachesTheMargins(widget: MenuBarWidget) throws {
        _ = NSApplication.shared
        let app = AppState()
        // Nothing from macOS's icon service: on GitHub's Intel runners it crashes in a loop, and the first
        // request for an icon once blocked the tests for 94 minutes (actions/runner-images#14751).
        RunningApps.shared.restrictToApplications = true
        IconCache.shared.executable = NSImage(size: NSSize(width: 16, height: 16))
        for _ in 0..<30 { app.monitor.apply(Self.extremeSample()) }
        let host = NSHostingView(rootView: MenuBarPanel(widget: widget) {}.environment(app))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["PANEL_PNG_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/panel-\(widget.rawValue).png"))
        }

        #expect(host.bounds.width == 320)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        let margin = Int(10 * scale)
        var inked = (left: 0, right: 0)
        for y in 0..<rep.pixelsHigh {
            for x in 0..<margin {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { inked.left += 1 }
                if (rep.colorAt(x: rep.pixelsWide - 1 - x, y: y)?.alphaComponent ?? 0) > 0.05 { inked.right += 1 }
            }
        }
        #expect(inked.left == 0, "\(widget.title): content in the left margin")
        #expect(inked.right == 0, "\(widget.title): content in the right margin")
    }

    @Test func processIconsFillTheirBitmaps() {
        let icon = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let reps = IconCache.thumbnail(icon).representations.compactMap { $0 as? NSBitmapImageRep }
        #expect(reps.map(\.pixelsWide) == [16, 32])
        for rep in reps {
            for (x, y) in [(0, 0), (rep.pixelsWide - 1, 0), (0, rep.pixelsHigh - 1), (rep.pixelsWide - 1, rep.pixelsHigh - 1)] {
                #expect((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.9, "\(rep.pixelsWide) px icon is empty at \(x), \(y)")
            }
        }
    }
}
