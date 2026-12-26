# Boxtop

A native macOS system monitor in SwiftUI, derived from [btop++](https://github.com/aristocratos/btop).

![Boxtop in dark mode](docs/screenshot.png)

![Boxtop in light mode](docs/screenshot-light.png)

Boxtop is a regular Mac app: a sidebar, flat rounded panes you can rearrange and resize,
charts and gauges, a native process table, light and dark mode, menus, and a Settings window.
It can also put live graphs and readings in the [Mac's menu bar](#menu-bar-widgets).
Under the hood, the macOS data collection is a port of btop's `src/osx` collectors, and
btop's `.theme` files can color the charts.

## Window

- **Sidebar:** search processes, show or hide panes (each row shows a live value), apply layouts, and see the top processes. At the bottom: the Mac's name and Settings. Toggle it with ⌃⌘S.
- **Panes:** each has a title row (drag it to move the pane) with maximize and hide buttons.
- **Process details:** opens as a side pane. It shows CPU and memory history, parent, start time, CPU time, threads, disk I/O, open files, the full command line, and Quit, Force Quit and Suspend.

| Pane | What it shows |
| --- | --- |
| **CPU** (⌘1) | Usage ring with user/system split, a stacked history chart, load average and uptime. Per-core bars are grouped by cluster on Apple Silicon (Efficiency / Performance / Super, read from the device tree). The header shows temperature, fan speed and battery. |
| **Memory** (⌘2) | Used memory with a storage-bar breakdown (app, wired, compressed, cached, free), pressure, history and swap. |
| **Disks** (⌘6) | One card per Finder-visible volume, with capacity and live read/write rates. |
| **Network** (⌘3) | Download and upload speed, peak and total, and a mirrored history chart. The interface menu uses friendly names (Wi-Fi, Ethernet). Speeds can be shown in bytes or bits. |
| **Processes** (⌘4) | Native table with app icons: % CPU, memory, CPU time, threads, PID, user, command. Click a header to sort; right-click the header to show, hide or reorder columns. A search field at the top filters by name, command, user or PID, and typing a letter in the table selects the next process starting with it. Also: tree view, an All / My / Applications / System filter, a context menu, and Activity Monitor-style Quit / Force Quit. |
| **GPU** (⌘5) | Utilization ring and history, clock, power, memory, and fan and temperature where available. Apple Silicon uses IOReport like btop; Intel and AMD GPUs use IOAccelerator statistics. |

### Panes and layout

btop's arrangement is the default, but every pane can be moved and resized:

- **Resize:** drag the gap between two panes. Double-click a gap to split the space evenly.
- **Move:** drag a pane by its title. Drop it on another pane's edge to dock beside it, on its center to swap the two, or on an edge of the window to make it a full-width row or full-height column. An outline shows where it will land.
- **Show and hide:** ⌘1–⌘6, a pane's × button, the sidebar, or Settings → Panes. A hidden pane comes back where it was.
- **Maximize:** double-click a pane's title, or ⌥⌘1–⌥⌘6. ⌥⌘0 restores the layout.
- **Presets:** btop (default), Process Focus, Graphs Only and Stacked, in the sidebar or under View → Layout. **Lock Layout** prevents accidental drags.

Panes adapt to their size: they rearrange their cards, and drop secondary details before anything gets cramped. The layout is saved between launches.

Other features:

- **Appearance:** follows the system, or set Light or Dark.
- **Chart colors:** the default palette, or any of btop's 41 bundled themes. Themes in `~/.config/btop/themes` and `~/Library/Application Support/Boxtop/themes` are picked up automatically.
- **Chart styles:** smooth area (default), bars, or btop's braille-like dots.
- **Screenshot mode** (Settings → General): hides your Mac's name, user name, network addresses, other volumes and third-party processes, so the window can be shared. The screenshots above use it.
- **[Menu bar widgets](#menu-bar-widgets)** (optional): CPU, GPU, memory, disk, network, power and temperature at a glance, even with the window closed.
- **Adjustable update interval** from 250 ms to 10 s. You can also pause updates and change the text size.
- **Live Dock icon** (optional), like Activity Monitor's: CPU history, CPU per core, memory, network or GPU, drawn in btop style. Pick it in Settings → Appearance, or right-click the Dock icon → Dock Icon. You can also show the current value and choose theme colors or btop's default palette.

![Dock icon modes](docs/dock-icon-modes.png)

The window stops drawing whenever it is completely hidden (covered, minimized, or on another Space). Sampling, graph history, the Dock icon and the menu bar widgets keep updating.

## Menu bar widgets

Boxtop can put live widgets in the Mac's menu bar, each with a glyph, a small graph and a value: CPU, GPU, memory, disk, network, power and temperature. These are all seven, in a dark and a light menu bar:

![The seven menu bar widgets, in a dark and a light menu bar](docs/menu-bar-widgets.png)

The widgets are newer than release 1.0.2, which only has a CPU graph in the menu bar. If the [Releases page](https://github.com/gargamel778/Boxtop/releases) has nothing newer yet, [build Boxtop from source](#build) to get them.

At first all widgets are off, except CPU if you had that graph on. Turn on the ones you want in Boxtop's Settings (⌘,) → Menu Bar. If one doesn't appear in the menu bar, the same page usually says why. See also [Where the widgets go](#where-the-widgets-go).

Each widget can show three parts. You choose which, and at least one stays on:

- **Glyph:** a small symbol for what the widget shows. On a Mac with a battery, Power's glyph is a battery filled to the nearest quarter, or a full one with a bolt while it charges.
- **Graph:** the last 24 updates as bars, newest on the right. With the default update interval of 1 s, that's 24 seconds.
- **Value:** the current reading, as a percentage where there is one.

For example, the settings in this picture give the menu bar at the top of it:

<img src="docs/menu-bar-settings.png" width="600" alt="Settings → Menu Bar with four widgets on: CPU with glyph, graph and value, Memory with glyph and value, Network with its value only, and Temperature with graph and value">

Click a widget to see its details. Buttons below them open Boxtop's window or the widget settings, or quit Boxtop.

![The details of the CPU, Memory, Network and GPU widgets](docs/menu-bar-panels.png)

The values in these pictures are made up. This is what each widget shows:

| Widget | Value | Graph | Details |
| --- | --- | --- | --- |
| **CPU** | Load | Load | User and system load, load average, top processes by CPU |
| **GPU** | Load | Load | Clock, power and temperature, where the Mac reports them |
| **Memory** | Share in use | Share in use | App, wired and compressed memory, pressure, swap, top processes by memory |
| **Disk** | Share of the startup disk in use | Reading plus writing on the startup disk | Its free space, read and write speed |
| **Network** | Download and upload speed | Download upward, upload downward | Interface, speeds, IP address |
| **Power** | Battery charge, or watts on a Mac without a battery | Power the Mac draws, or the battery charge if the Mac doesn't report it | Battery state, time left or until full, watts, top processes by CPU |
| **Temperature** | CPU temperature | CPU temperature, from 30 to 100 °C | Hottest core, GPU temperature and fan speeds, where the Mac reports them, and top processes by CPU |

The GPU and Network widgets show the GPU and the network interface picked in those panes of Boxtop's window.

With any widget on, Boxtop keeps running when you close its window. To have the widgets after a restart too, add Boxtop to Open at Login in System Settings → General → Login Items & Extensions.

### Where the widgets go

- **Order:** new widgets go left of the icons that are already there. Until you rearrange the icons, CPU is rightmost, and the others follow to its left in the order of the table. To rearrange them, hold ⌘ and drag one. Dragging a widget out of the menu bar that way turns it off.
- **Room:** macOS leaves out icons that don't fit, for example beside a MacBook's notch. To make room, turn off some widgets, or the glyph, graph or value of some.
- **Menu bar managers:** an app such as Ice puts new icons in its hidden section. Open that section, hold ⌘, and drag one widget to the icons that are always in view. Once the section is closed again, Boxtop puts the others beside that widget within a few seconds, in the order of the table, while there's room. If other icons need the room later, Boxtop hides as many of these widgets as needed, starting at the end of the table. It tries again after 10 minutes, or when you change a widget. Widgets you moved yourself stay where they are.

So far, the placement has only been tested on macOS 26, with Ice and on one display.

## Requirements

- macOS 15 (Sequoia) or later, on Apple Silicon or Intel. The app is a universal binary.
- Xcode 16 or later to build

## Install

1. Download `Boxtop-<version>.zip` from the [Releases page](https://github.com/gargamel778/Boxtop/releases), and the `.sha256` file next to it if you want to check the download.
2. Unzip it and move `Boxtop.app` to `/Applications`.
3. Open it. The first launch needs one extra step, described below.

### Opening an app that isn't notarized

Boxtop's releases are not notarized by Apple and not signed with a developer certificate. They carry an ad-hoc signature, which shows the app hasn't been changed since it was built but doesn't identify who built it. (An app can't be fully unsigned: Apple Silicon Macs only run signed code.) Browsers mark downloads as quarantined, so on the first launch Gatekeeper stops Boxtop with a message that Apple could not verify it is free of malware.

Allow it once per downloaded version, in either of these ways:

- **System Settings:** open Boxtop and close the warning. Then go to System Settings → Privacy & Security, scroll down to Security, and click **Open Anyway** next to the message about Boxtop. Confirm with your password or Touch ID, then click Open.
- **Terminal:** remove the quarantine flag the browser added:

  ```bash
  xattr -dr com.apple.quarantine /Applications/Boxtop.app
  ```

On macOS 15 and later, right-click → Open no longer skips this check.

### Checking the download

Compare the zip with the published checksum (run this where you downloaded both files):

```bash
shasum -a 256 -c Boxtop-<version>.zip.sha256
```

After unzipping, check that the signature is intact. `Signature=adhoc` is expected:

```bash
codesign --verify --deep --strict /Applications/Boxtop.app && codesign -dv /Applications/Boxtop.app
```

You can also skip all of this: [build Boxtop from source](#build). Apps you build yourself aren't quarantined, so they open normally, and you can [sign the build with your own certificate](#signing-with-your-own-certificate) if you want to give it your identity or copy it to other Macs.

### Troubleshooting

- **"Boxtop is damaged and can't be opened":** the app was changed after it was signed, usually by an unzip tool that dropped files. Delete it, unzip the download again with Finder (or `ditto -x -k Boxtop-<version>.zip .`), move it to `/Applications` and remove the quarantine flag as above.
- **No Open Anyway button:** it appears for about an hour after a blocked launch, so open Boxtop again and then look. On Macs managed by an organization, the administrator may have turned it off; build from source or ask them.
- **Settings don't stick, or the app runs from a strange path:** macOS runs a quarantined app that was never moved from a random read-only location (App Translocation). Move Boxtop to `/Applications` before opening it.
- **After an update:** each new download is quarantined again, so allow it once more.

Boxtop doesn't ask for any privacy permissions (no Accessibility, Full Disk Access or Screen Recording). It reads the same system counters as Activity Monitor.

## Build

With Xcode 16 or later installed, get the source and build the app:

```bash
git clone https://github.com/gargamel778/Boxtop.git
cd Boxtop
scripts/build-app.sh
```

This builds a universal release `build/Boxtop.app` (ad-hoc signed). Copy it to `/Applications` if you like. It opens without the Gatekeeper prompt, because only downloaded files are quarantined.

To build for one architecture only (faster):

```bash
ARCHS=arm64 scripts/build-app.sh
```

For development, run it straight from SwiftPM, or open `Package.swift` in Xcode:

```bash
swift run
```

Run the tests:

```bash
swift test
```

To package a release (universal build, zip and SHA-256 checksum in `dist/`):

```bash
VERSION=1.0.0 scripts/package-release.sh
```

That zip is ad-hoc signed, like the GitHub releases. With a Developer ID certificate, the same script also notarizes it (see below).

### Signing with your own certificate

The ad-hoc signature is all your own Mac needs. To give the app an identity instead, for example to run it on other Macs, re-sign it with a certificate from your Apple account after building. These commands list the signing identities in your keychain and show the exact name to pass to `codesign`:

```bash
security find-identity -v -p codesigning
```

- **Apple Development** is free with any Apple Account: in Xcode, open Settings → Accounts, add your account, then Manage Certificates → + → Apple Development. It's fine for your own Macs, but a downloaded copy on another Mac still needs Open Anyway.

  ```bash
  codesign --force --deep --sign "Apple Development: you@example.com (TEAMID)" build/Boxtop.app
  ```

- **Developer ID Application** needs a paid Apple Developer Program membership. `package-release.sh` signs with it using the hardened runtime and a timestamp, has Apple notarize the app, staples the result and zips it into `dist/`. That copy opens on any Mac without warnings:

  ```bash
  # once: store your Apple ID and an app-specific password (from account.apple.com) in the keychain
  xcrun notarytool store-credentials boxtop-notary --apple-id you@example.com --team-id TEAMID
  VERSION=1.0.0 SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=boxtop-notary scripts/package-release.sh
  ```

Either certificate writes its Apple account's name and team ID into the app's signature, where anyone with a copy can read it (`codesign -dv`).

### App icon

`scripts/make-icon.swift` draws six icon designs. To use one as the app icon, pass its name, then rebuild:

```bash
swift scripts/make-icon.swift dashboard
```

To render every design to a folder for comparison:

```bash
swift scripts/make-icon.swift --all /tmp/icons
```

![Icon options](docs/icon-options.png)

### Checking hardware support

`--diagnose` prints what every collector sees: sensor source, the SMC keys it probed, HID sensors, GPUs, disks and timings. It doesn't open a window, so it works over SSH, which is handy on Intel Macs and hackintoshes:

```bash
/Applications/Boxtop.app/Contents/MacOS/Boxtop --diagnose
```

To install a build on another Mac over SSH (key-based login) and print its diagnostics:

```bash
scripts/deploy-remote.sh user@host
```

## Keyboard

| Keys | Action |
| --- | --- |
| ⌘1 – ⌘6 | Show or hide CPU / Memory / Network / Processes / GPU / Disks |
| ⌥⌘1 – ⌥⌘6, ⌥⌘0 | Maximize a pane, restore the layout |
| ⌃⌘S | Show or hide the sidebar |
| ⌘F | Search processes (the Processes pane's search field) |
| ⌘I | Show or hide process details |
| ⌫ or ⌘⌫ | Quit the selected process (asks Quit / Force Quit / Cancel) |
| ⌥⌘⌫ | Force quit the selected process |
| ⌘T | Tree view |
| ⌘+ / ⌘− | Faster / slower updates |
| ⌘P | Pause or resume updates |
| ⌥⌘= / ⌥⌘− | Bigger / smaller text |

In the process table, the arrow keys move the selection, and Return or a double-click opens the details. Type a letter to select the next process whose name starts with it; press it again for the one after. Typing quickly matches more of the name (“saf” for Safari). In the search field, ↓ or Return moves to the table, and Esc clears the search.

Quit asks before sending anything. Other terminating signals from the Send Signal menu ask too (you can turn that off in Settings → Processes). Just before sending, Boxtop checks the pid and process start time again, so a recycled pid never receives a signal meant for a process that has exited.

## How it maps to btop

| Boxtop | btop source |
| --- | --- |
| `Sources/CSysInfo/smc.c` | `src/osx/smc.cpp` (Intel temperatures; also fans) |
| `Sources/CSysInfo/hid_sensors.c` | `src/osx/sensors.cpp` (Apple Silicon temperatures) |
| `Sources/CSysInfo/gpu_ioreport.c` | `Gpu::AppleSilicon` in `src/osx/btop_collect.cpp` |
| `Sources/CSysInfo/net_proc.c` | `NET_RT_IFLIST2` counters and `KERN_PROCARGS2` parsing from `Net::collect` and `Proc::collect` |
| `Sources/Boxtop/Collectors/*.swift` | `Cpu`, `Mem`, `Net`, and `Proc` collectors in `src/osx/btop_collect.cpp` |
| `Sources/Boxtop/Theme/Theme.swift` | `Default_theme` and the color fallback rules in `src/btop_theme.cpp` |
| `Resources/themes/` | `themes/` |

All collectors run on one background queue (btop's Runner thread). Each update hands an
immutable sample to a main-actor model, which keeps the graph histories.

### Differences from btop

- **Memory "used"** follows Activity Monitor (app + wired + compressed) instead of btop's active + wired. This makes the numbers match the rest of macOS. Pressure, wired, and compressed memory are shown too.
- **Disks** hides system volumes marked `MNT_DONTBROWSE` (VM, Preboot, Time Machine snapshots, and so on). This matches Finder; there is a setting to show them. For `/`, I/O from all volumes in the APFS volume group (System and Data) is added together. btop only counts the read-only system snapshot there.
- **Temperatures:** btop creates a new HID client on every read. Boxtop caches the client and reads sensors at most every 1.5 s, which keeps fast update intervals cheap.
- **Process state:** macOS reports almost every process as `SRUN`. Boxtop uses the running-thread count to tell running processes from sleeping ones, the way `ps` does.
- **GPU:** btop only supports the Apple Silicon GPU. Boxtop also uses IOAccelerator statistics, so Intel iGPUs and AMD dGPUs show up too.

## Notes and limitations

- **Root-owned processes:** you can't signal processes owned by root or another user. Boxtop shows a clear error, and memory and thread counts for those processes read 0, just like btop run without `sudo`.
- **Apple Silicon CPU frequency** is not available through public interfaces, the same as in btop. Intel Macs show the nominal frequency.
- **Private interfaces:** IOReport and the HID thermal sensors are private macOS APIs, as in btop. They are loaded or declared defensively, and if one is missing the related readings are just hidden. These APIs also mean the app can't go on the Mac App Store, and it is not sandboxed.
- **Intel support:** tested on an Intel desktop (Core i7, AMD Radeon and Intel UHD graphics, macOS 26). The SMC provides CPU package and per-core temperatures and fan speeds, and both GPUs report utilization; the AMD GPU also reports temperature, power, clock, fan and VRAM. Use `--diagnose` to see which sensors your Mac exposes. It hasn't been tested on macOS 15 yet.
- **Rosetta warning:** if you force the Intel slice to run on an Apple Silicon Mac (`arch -x86_64 …`), macOS shows a "won't open on macOS 28" notice, because Rosetta is being retired. Launched normally, the app runs natively and the warning doesn't appear.

## License

Apache License 2.0. Boxtop is a derivative work of btop, Copyright 2021 Aristocratos.
See [LICENSE](LICENSE) and [NOTICE](NOTICE) for which files were derived and how they were changed.
