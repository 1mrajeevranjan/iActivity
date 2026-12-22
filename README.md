# iActivity

A native macOS menu bar system monitor — CPU, GPU, memory, disk, battery, and network — presented in a frosted-glass popover that anchors to its own menu bar icon, in the style of Calendar and Control Center.

## Features

- **Six live categories** — CPU, GPU, Memory, Disk, Battery, Network — each with a hero gauge, detail tiles, a history chart, and a top-5 process breakdown.
- **Four chart styles** — line, area, bars or stepped, chosen once in Settings and applied to the dashboard and the menu bar together.
- **Performance / efficiency split** — on Apple Silicon the CPU tab reads both clusters separately, over one shared chart. The overall average describes neither cluster on its own.
- **Cluster names come from macOS** — labels are read from `hw.perflevelN.name`, so they are whatever the kernel calls the clusters on the chip you are actually running ("Performance" and "Efficiency" today). Nothing here hardcodes a per-chip table, so a new generation is named correctly without an app update, and Intel — which reports no clusters — simply shows `Core N`.
- **Native popover presentation** — the dashboard drops from the menu bar icon with a genuine pointed beak, matching Apple's own menu extras. Re-anchors on every open as neighboring menu bar icons shift, and slides its beak to stay aimed at the icon if the panel gets clamped against a screen edge.
- **Glass pill tab bar** — switching categories slides a shared glass pill under the selection with a spring animation; content transitions in the same direction. Respects Reduce Motion.
- **Full thermal monitoring** — real-time temperature for every component via SMC, in Celsius or Fahrenheit.
- **Settings window** (native grouped form, `⌘,`):
  - Launch at Login
  - Show/hide Dock icon
  - Appearance: Light / Dark / Auto
  - Temperature unit: Celsius / Fahrenheit
  - Chart style: Line / Area / Bars / Stepped
  - Menu bar categories — any combination, not just one
  - Show/hide temperature in the menu bar
  - Show/hide graphs in the menu bar
  - Refresh interval: 1s / 2s / 5s
- **Menu bar, not just a number** — show any combination of the six categories at once, each with its reading and a live mini chart of its recent history.
- **Power-aware by design** — every category the menu bar is *not* showing, plus the system-wide process scanner, is fully paused while the dashboard is closed and resumes instantly when it's opened. Idle cost scales with how many categories you pin to the menu bar: one is a fraction of a percent, five is five times that.
- **Accessible** — VoiceOver labels throughout, Reduce Motion and Reduce Transparency respected, Full Keyboard Access, Increase Contrast–aware.
- **Menu bar only** — no Dock icon by default (optional), launches at login on request.
- **Background updates for website installs** — signed updates download automatically, then install with a quick relaunch when dashboard and settings are closed. Automatic updates can be disabled in Settings.
- **Release notes** — dismissible notes at the top of the dashboard, synced from the website for the installed version and available offline.

## Usage

On first launch, a welcome screen offers to enable Launch at Login and, if the app isn't already there, move itself to `/Applications`.

- **Left-click** the menu bar strip — toggle the dashboard.
- **Right-click** — Settings…, Quit.
- **Esc** — closes the Settings window.

## Requirements

- macOS 26 (Tahoe) or later
- Xcode 26+ to build from source

## Building from source

Open `iActivity.xcodeproj` in Xcode and press ⌘R. Xcode's Run builds the sandboxed App Store
configuration, signed with your team.

```bash
git clone https://github.com/1mrajeevranjan/iActivity.git
cd iActivity

# Build (unsandboxed, ad-hoc signed) and run ./build/iActivity.app
./script/build_and_run.sh
```

### Distributing

- **Mac App Store:** in Xcode, Product ▸ Archive, then Distribute App ▸ App Store Connect.
  Version and App Store build number live in the project's Build Settings.
- **Direct download:** `./script/build_and_package.sh` builds a signed, notarized universal DMG and its update signature in `build/updates/` using the `iActivityDirect` scheme. See [publishing updates](docs/UPDATES.md).

## Testing

Unit tests cover panel-anchoring geometry, temperature conversion, and the settings enums, using [Swift Testing](https://developer.apple.com/documentation/testing):

```bash
swift test
```

`Package.swift` compiles the same sources only so the tests run without Xcode; the app is built
from `iActivity.xcodeproj`.

## Project structure

```
iActivity/
├── Package.swift             # SwiftPM test entry point
├── iActivity.xcodeproj/      # App target, signing, distribution
├── Sources/iActivity/
│   ├── App/                 # Entry point, app setup, popover window and anchoring
│   ├── Monitors/            # Hardware data sources and monitoring orchestration
│   ├── Views/               # Dashboard, category views, settings, onboarding
│   │   └── Components/      # Shared rows, tiles, charts and popover shape
│   └── Theme/               # Design tokens and surface styles
├── Resources/               # App icon
├── packaging/               # Info.plist, entitlements and privacy manifest
├── script/                  # Build, run and distribution scripts
├── Tests/iActivityTests/    # Swift Testing unit tests
├── docs/                    # Privacy policy
└── videos/                  # Local promotional video project (not tracked)
```

Generated build caches stay in `.build/`; app and installer outputs go in `build/`.
Privacy policy: [docs/PRIVACY.md](docs/PRIVACY.md).

## Architecture notes

- **Data collection** uses low-level system APIs directly — `host_processor_info`, `libproc`, IOKit, and SMC — rather than shelling out to CLI tools, keeping overhead minimal.
- Each monitor owns its own `Timer` and refresh cadence; `SystemMonitor` pauses/resumes them based on whether the dashboard is visible and which category the menu bar is displaying.
- The dashboard panel is a borderless `NSPanel` hosting SwiftUI content; its beak shape and the card are drawn as one continuous path so a translucent material fills both without a visible seam.

## License

No license has been specified for this project — all rights reserved by the author. Contact the repository owner before reuse or redistribution.
