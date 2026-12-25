import Foundation
import Testing
@testable import Boxtop

@Suite struct MenuBarReadingTests {
    @Test func compactRatesKeepThreeDigits() {
        #expect(Fmt.compactRate(0, bits: false) == "0 B/s")
        #expect(Fmt.compactRate(999, bits: false) == "999 B/s")
        #expect(Fmt.compactRate(999.6, bits: false) == "1.0 KB/s")
        #expect(Fmt.compactRate(1_234, bits: false) == "1.2 KB/s")
        #expect(Fmt.compactRate(9_960, bits: false) == "10 KB/s")
        #expect(Fmt.compactRate(512_000, bits: false) == "512 KB/s")
        #expect(Fmt.compactRate(999_499, bits: false) == "999 KB/s")
        #expect(Fmt.compactRate(999_500, bits: false) == "1.0 MB/s")
        #expect(Fmt.compactRate(8_400_000, bits: false) == "8.4 MB/s")
        #expect(Fmt.compactRate(1_000_000, bits: true) == "8.0 Mbps")
        #expect(Fmt.compactRate(125, bits: true) == "1.0 Kbps")
    }

    @Test func compactRatesSurviveBadInput() {
        #expect(Fmt.compactRate(.nan, bits: false) == "0 B/s")
        #expect(Fmt.compactRate(-5, bits: false) == "0 B/s")
        #expect(Fmt.compactRate(.infinity, bits: false) == "0 B/s")
        #expect(Fmt.compactRate(1e30, bits: false).hasSuffix(" TB/s"))
    }

    @Test func graphsShowTheLast24ValuesAsFractions() {
        let fractions = MenuBarReading.fractions((0..<30).map(Double.init), of: 29)
        #expect(fractions.count == MenuBarReading.graphLength)
        #expect(fractions.first == 6.0 / 29)
        #expect(fractions.last == 1)
        #expect(MenuBarReading.fractions([150, -3, .nan, 50], of: 100) == [1, 0, 0, 0.5])
        #expect(MenuBarReading.fractions([1, 2], of: 0).isEmpty)
    }

    @Test func rateGraphsScaleToTheirPeakButNotBelowTheFloor() {
        #expect(MenuBarReading.scale([2_000, 5_000], floor: 10_000) == 10_000)
        #expect(MenuBarReading.scale([2_000, 50_000], [80_000], floor: 10_000) == 80_000)
        // A spike that has scrolled out of the graph no longer sets the scale.
        let scrolledOut = [1_000_000.0] + Array(repeating: 20_000.0, count: MenuBarReading.graphLength)
        #expect(MenuBarReading.scale(scrolledOut, floor: 10_000) == 20_000)
        #expect(MenuBarReading.scale([.infinity, 30_000], floor: 10_000) == 30_000)
    }

    @Test func percentagesAreWholeAndClamped() {
        #expect(MenuBarReading.percent(42.4) == "42%")
        #expect(MenuBarReading.percent(7.2) == "7%")
        #expect(MenuBarReading.percent(99.6) == "100%")
        #expect(MenuBarReading.percent(140) == "100%")
        #expect(MenuBarReading.percent(-1) == "0%")
        #expect(MenuBarReading.percent(.nan) == "0%")
    }
}

@Suite struct MenuBarPlacementTests {
    @Test func widgetsGoInFromTheRightInListOrder() {
        // Nothing there yet: all of them, in list order (each lands left of the one before).
        #expect(MenuBarWidget.placement(shown: [.cpu, .disk, .temperature], inMenuBar: [], positioned: [])
                == [.cpu, .disk, .temperature])
        // GPU joins CPU and Memory: Memory comes out and goes back in after it, staying left of it.
        #expect(MenuBarWidget.placement(shown: [.cpu, .gpu, .memory], inMenuBar: [.cpu, .memory], positioned: []) == [.gpu, .memory])
        #expect(MenuBarWidget.placement(shown: [.cpu, .gpu], inMenuBar: [.cpu, .gpu], positioned: []).isEmpty)
    }

    @Test func widgetsWithASavedPositionAreLeftAlone() {
        let shown: Set<MenuBarWidget> = [.cpu, .gpu, .memory, .disk]
        #expect(MenuBarWidget.placement(shown: shown, inMenuBar: [.cpu, .memory, .disk], positioned: [.cpu, .memory]) == [.gpu, .disk])
    }

    /// Status bar windows on screen in a measured menu bar where six of seven widgets were hidden
    /// (Ice running). The hidden widgets sat off screen, left of a 5016 pt-wide item.
    @Test func onlyWidgetsWithAWindowOnScreenCountAsDrawn() {
        let places: [(CGFloat, CGFloat)] = [(1329, 33), (1362, 98), (1460, 37), (1497, 32), (1529, 36), (1934, 124)]
        let drawn = places.map { CGRect(x: $0.0, y: 0, width: $0.1, height: 39) }
        func widget(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 1290, width: width, height: 39) }

        #expect(MenuBarWidget.isDrawn(widget(1362, 98), among: drawn))        // CPU, shown
        #expect(MenuBarWidget.isDrawn(widget(1362.4, 98.6), among: drawn))    // fractional frame
        #expect(!MenuBarWidget.isDrawn(widget(-4057, 98), among: drawn))      // GPU, off screen
        #expect(!MenuBarWidget.isDrawn(widget(1362, 121), among: drawn))      // same place, other width
        #expect(!MenuBarWidget.isDrawn(widget(1362, 98), among: []))
    }
}

@MainActor
@Suite struct MenuBarPreferencesTests {
    /// Runs `body` against a throwaway defaults domain.
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "BoxtopTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    @Test func theOldCPUGraphBecomesTheCPUWidget() {
        withDefaults { defaults in
            defaults.set(true, forKey: "showMenuBarExtra")
            #expect(Preferences(defaults: defaults).menuBarWidgets == [.cpu])
        }
        withDefaults { defaults in
            #expect(Preferences(defaults: defaults).menuBarWidgets.isEmpty)
        }
    }

    @Test func widgetsAndTheirPartsAreKept() {
        withDefaults { defaults in
            defaults.set(true, forKey: "showMenuBarExtra")
            let prefs = Preferences(defaults: defaults)
            prefs.setMenuBar(.cpu, shown: false)
            prefs.setMenuBar(.network, shown: true)
            prefs.setMenuBar(.power, shown: true)
            prefs.setMenuBar(.network, part: .glyph, on: false)

            let reopened = Preferences(defaults: defaults)
            #expect(reopened.menuBarWidgets == [.network, .power])
            #expect(reopened.parts(for: .network) == [.graph, .value])
            #expect(reopened.parts(for: .power) == .all)
        }
    }

    @Test func aWidgetKeepsItsLastPart() {
        withDefaults { defaults in
            let prefs = Preferences(defaults: defaults)
            prefs.setMenuBar(.memory, part: .glyph, on: false)
            prefs.setMenuBar(.memory, part: .graph, on: false)
            prefs.setMenuBar(.memory, part: .value, on: false)
            #expect(prefs.parts(for: .memory) == .value)
        }
    }

    @Test func unknownAndEmptyStoredValuesAreIgnored() {
        withDefaults { defaults in
            defaults.set(["cpu", "toaster"], forKey: "menuBarWidgets")
            defaults.set(["cpu": 0, "disk": 2, "toaster": 7], forKey: "menuBarParts")
            let prefs = Preferences(defaults: defaults)
            #expect(prefs.menuBarWidgets == [.cpu])
            #expect(prefs.parts(for: .cpu) == .all)
            #expect(prefs.parts(for: .disk) == .graph)
        }
    }
}
