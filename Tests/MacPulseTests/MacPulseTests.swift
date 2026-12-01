import AppKit
import SwiftUI
import XCTest
@testable import MacPulse

final class MacPulseTests: XCTestCase {
    func testChargeGovernorSafetyFloorOverridesDischargeAndLimit() {
        let result = ChargeGovernorPolicy.decideAction(
            percentage: 20,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: true,
            topUpRequested: false
        )
        XCTAssertEqual(result.action, .enableCharging)
        XCTAssertTrue(result.shouldCancelDischarge)
    }

    func testChargeGovernorPausesAtLimitAndHysteresis() {
        let atLimit = ChargeGovernorPolicy.decideAction(
            percentage: 80,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: false
        )
        XCTAssertEqual(atLimit.action, .pauseCharging)

        // 79% is within 2% hysteresis band -> no churn
        let hysteresis = ChargeGovernorPolicy.decideAction(
            percentage: 79,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: false
        )
        XCTAssertEqual(hysteresis.action, .none)

        // 78% drops below hysteresis -> re-enable charging
        let below = ChargeGovernorPolicy.decideAction(
            percentage: 78,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: false
        )
        XCTAssertEqual(below.action, .enableCharging)
    }

    func testChargeGovernorDischargeAndTopUpLifecycle() {
        let discharging = ChargeGovernorPolicy.decideAction(
            percentage: 92,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: true,
            topUpRequested: false
        )
        XCTAssertEqual(discharging.action, .forceDischarge)
        XCTAssertFalse(discharging.shouldCancelDischarge)

        let reachedTarget = ChargeGovernorPolicy.decideAction(
            percentage: 80,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: true,
            topUpRequested: false
        )
        XCTAssertEqual(reachedTarget.action, .pauseCharging)
        XCTAssertTrue(reachedTarget.shouldCancelDischarge)

        let toppingUp = ChargeGovernorPolicy.decideAction(
            percentage: 85,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: true
        )
        XCTAssertEqual(toppingUp.action, .enableCharging)
        XCTAssertFalse(toppingUp.shouldCancelTopUp)

        let toppedUp = ChargeGovernorPolicy.decideAction(
            percentage: 100,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: true
        )
        XCTAssertEqual(toppedUp.action, .enableCharging)
        XCTAssertTrue(toppedUp.shouldCancelTopUp)

        // Starting or waking above limit (or stopping discharge above limit) holds AC instead of discharging
        let heldAboveLimit = ChargeGovernorPolicy.decideAction(
            percentage: 100,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: false,
            holdACAboveLimit: true
        )
        XCTAssertEqual(heldAboveLimit.action, .enableCharging)

        // Once at the limit, holdACAboveLimit does not prevent pausing
        let atLimitWithHoldFlag = ChargeGovernorPolicy.decideAction(
            percentage: 80,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: false,
            holdACAboveLimit: true
        )
        XCTAssertEqual(atLimitWithHoldFlag.action, .pauseCharging)
    }

    func testSafeCacheEntryProtection() {
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: "com.apple.Safari"))
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: "CloudKit"))
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: "GeoServices"))
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: "Homebrew"))
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: "pip"))
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: "ms-playwright"))
        XCTAssertFalse(StorageCleanerService.isSafeCacheEntry(name: ""))
        XCTAssertTrue(StorageCleanerService.isSafeCacheEntry(name: "Google"))
        XCTAssertTrue(StorageCleanerService.isSafeCacheEntry(name: "com.spotify.client"))
    }

    func testFormatters() {
        XCTAssertEqual(Formatters.bytes(1_500_000_000), "1.50 GB")
        XCTAssertEqual(Formatters.speed(512_000), "512 KB/s")
        XCTAssertEqual(Formatters.temperature(40.0, useFahrenheit: true), "104°F")
        XCTAssertEqual(Formatters.temperature(40.0, useFahrenheit: false), "40°C")
        XCTAssertEqual(Formatters.uptime(4 * 86400 + 3600), "4d 1h")
    }

    @MainActor
    func testRenderHeadlessScreenshots() throws {
        guard ProcessInfo.processInfo.environment["MACPULSE_RENDER_SCREENSHOTS"] == "1" else { return }

        let outDir = URL(fileURLWithPath: "/Users/krding/Projects/MacPulse/Assets/Screenshots")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let state = AppState()
        state.helperInstalled = true
        state.limiterEnabled = true
        state.chargeLimitPercent = 80
        state.useFahrenheit = true

        state.cpu = CPUSnapshot(
            chipName: "Apple M1 Pro",
            userPercent: 14.2,
            systemPercent: 6.8,
            totalPercent: 21.0,
            availablePercent: 79.0,
            temperatureCelsius: 41.5,
            uptimeSeconds: 4 * 86400 + 6 * 3600,
            history: [12, 15, 18, 14, 22, 19, 16, 25, 29, 21, 18, 14, 17, 24, 20, 18, 16, 23, 21, 19, 15, 20, 26, 22, 19, 21].map {
                CPUSample(user: Double($0) * 0.68, system: Double($0) * 0.32)
            }
        )
        state.memory = MemorySnapshot(
            totalBytes: 16 * 1_073_741_824,
            availableBytes: UInt64(5.42 * 1_073_741_824),
            appBytes: UInt64(6.1 * 1_073_741_824),
            wiredBytes: UInt64(2.8 * 1_073_741_824),
            compressedBytes: UInt64(1.68 * 1_073_741_824),
            usedPercent: 66.1
        )
        state.battery = BatterySnapshot(
            percentage: 80,
            isCharging: false,
            isPluggedIn: true,
            isFullyCharged: false,
            cycleCount: 264,
            maxCycleCount: 1000,
            healthPercent: 88,
            temperatureCelsius: 29.4,
            watts: 0.0,
            timeRemainingMinutes: nil
        )
        state.storage = StorageSnapshot(
            totalBytes: 500_000_000_000,
            availableBytes: 168_400_000_000,
            usedBytes: 331_600_000_000,
            trashBytes: 12_400_000,
            trashAccessDenied: false,
            ssdHealthPercent: 96,
            ssdTempCelsius: 31.0,
            categories: [
                StorageCategory(id: "apps", name: "Applications", bytes: 38_400_000_000, colorHex: "#FF5A79"),
                StorageCategory(id: "docs", name: "Documents", bytes: 24_200_000_000, colorHex: "#5B8CFF"),
                StorageCategory(id: "media", name: "Media", bytes: 19_600_000_000, colorHex: "#2EE59D"),
                StorageCategory(id: "dev", name: "Developer", bytes: 42_800_000_000, colorHex: "#B56BFF"),
                StorageCategory(id: "other", name: "System & Other", bytes: 206_600_000_000, colorHex: "#D8D6E8")
            ],
            hasBreakdown: true
        )
        state.network = NetworkSnapshot(
            isConnected: true,
            interfaceLabel: "Wi-Fi",
            connectionType: "Wi-Fi connection",
            securityLabel: "WPA3 Personal",
            securityIsStrong: true,
            localIP: "192.168.1.42",
            rssi: -42,
            uploadBytesPerSec: 1_240_000,
            downloadBytesPerSec: 18_600_000,
            totalDownloadBytes: 2_480_000_000,
            totalUploadBytes: 860_000_000,
            downloadHistory: [2, 5, 14, 28, 19, 12, 8, 22, 35, 18, 9, 6, 15, 24, 18.6].map { $0 * 1_000_000 },
            uploadHistory: [0.4, 0.8, 2.1, 1.5, 0.9, 3.2, 1.8, 0.7, 1.1, 2.4, 1.6, 0.9, 1.4, 1.24].map { $0 * 1_000_000 }
        )
        state.speedTestResult = SpeedTestResult(downloadMbps: 412, uploadMbps: 185, latencyMs: 14)
        state.bluetoothDevices = [
            BluetoothDeviceItem(id: "1", name: "MX Keys Mini", batteryPercent: 95, deviceType: "keyboard"),
            BluetoothDeviceItem(id: "2", name: "MX Anywhere 2", batteryPercent: 50, deviceType: "computermouse")
        ]
        state.topCPUConsumers = [
            ProcessConsumer(id: 1, name: "Safari", cpuPercent: 11.4, memoryBytes: 1_800_000_000, bundleIdentifier: nil, appBundlePath: "/Applications/Safari.app", isApp: true),
            ProcessConsumer(id: 2, name: "Xcode", cpuPercent: 5.2, memoryBytes: 2_400_000_000, bundleIdentifier: nil, appBundlePath: "/Applications/Xcode.app", isApp: true),
            ProcessConsumer(id: 3, name: "Terminal", cpuPercent: 1.8, memoryBytes: 180_000_000, bundleIdentifier: nil, appBundlePath: "/System/Applications/Utilities/Terminal.app", isApp: true)
        ]
        state.junkCategories = [
            JunkCategory(id: "caches", name: "User App Caches", subtitle: "~/Library/Caches (non-Apple)", paths: [], bytes: 14_200_000_000, isSelected: true),
            JunkCategory(id: "logs", name: "Application Logs", subtitle: "~/Library/Logs", paths: [], bytes: 1_120_000_000, isSelected: true)
        ]

        func render<V: View>(_ view: V, name: String) throws {
            let framed = view
                .padding(14)
                .frame(width: PulseTheme.popoverWidth)
                .background(
                    ZStack {
                        LinearGradient(
                            colors: [PulseTheme.bgTop, PulseTheme.bgMid, PulseTheme.bgBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        RadialGradient(
                            colors: [PulseTheme.purple.opacity(0.14), Color.clear],
                            center: .topTrailing,
                            startRadius: 10,
                            endRadius: 240
                        )
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
                .preferredColorScheme(.dark)

            let hosting = NSHostingView(rootView: framed)
            let fit = hosting.fittingSize
            hosting.frame = NSRect(origin: .zero, size: fit)
            hosting.layoutSubtreeIfNeeded()

            // Render at 2x Retina scale using real AppKit layer/backing so native controls (Toggle switches) render accurately
            let scale: CGFloat = 2.0
            let w = Int(ceil(fit.width * scale))
            let h = Int(ceil(fit.height * scale))
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else {
                XCTFail("Failed to create bitmap rep for \(name)")
                return
            }
            rep.size = fit
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                XCTFail("Failed to encode PNG for \(name)")
                return
            }
            try png.write(to: outDir.appendingPathComponent("\(name).png"))
        }

        try render(OverviewView(state: state), name: "overview")
        try render(BatteryDetailView(state: state), name: "battery")
        try render(CPUDetailView(state: state), name: "cpu")
        try render(NetworkDetailView(state: state), name: "network")
    }
}
