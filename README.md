# MacPulse

A lightweight, native macOS menu bar utility built in **Swift 6 + SwiftUI** combining system telemetry, safe junk cleaning, and Apple Silicon battery charge limiting—with ~0% idle CPU and zero third-party dependencies.

## Features
- **System Overview & Drill-Down Modals**:
  - **CPU**: Live rolling User/System sparkline, Apple Silicon die temperature (`IOHIDEventSystemClient`), uptime, and top app consumers with Quit.
  - **Battery & Charge Limiter**: Segmented charge ring, cycle count, health %, temperature, live wattage, 50%–100% charge limit, Discharge, and Top Up (supports Apple Silicon SMC keys including macOS 26 Tahoe `CHIE`).
  - **Storage & Safe Junk Cleaner**: Category donut breakdown, Trash, and selective cleaning of safe regenerable caches, logs, and opt-in developer caches (Xcode DerivedData, Homebrew, npm, pip).
  - **Memory**: App / Wired / Compressed breakdown, Memory Free Up (`purge`), and top RAM consumers with Quit.
  - **Network**: Local IP, Wi-Fi security rating, RSSI, live Download/Upload sparklines, and built-in speed test (`networkQuality`).
  - **Connected Devices**: Paired & connected Bluetooth peripherals with live battery percentages.
- **Battery-Friendly Architecture**: Event-driven `IOPSNotificationCreateRunLoopSource` (zero idle background timer wakeups), popover-gated telemetry polling, `@Observable` fine-grained updates, and cached icons/telemetry.

## Build & Install

```bash
./Scripts/build-app.sh
cp -R dist/MacPulse.app /Applications/MacPulse.app
open /Applications/MacPulse.app
```

For Battery Charge Limiting and Memory Free Up, open **MacPulse → Settings → Install Helper…** (uses macOS's native administrator prompt to install `/usr/local/bin/macpulse-smc`).

## Tests

```bash
swift test
```
