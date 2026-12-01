import Foundation
import IOKit
import IOKit.ps

// MARK: - Battery Models

enum ChargeLimiterMode: String, Sendable {
    case normal      // Charging allowed up to 100% (or limiter disabled)
    case limited     // Holding at/near charge limit (charging paused)
    case discharging // Forced battery discharge while on AC
    case topUp       // Temporarily charging to 100%, then returns to limited
}

struct BatterySnapshot: Equatable, Sendable {
    let percentage: Int
    let isCharging: Bool
    let isPluggedIn: Bool
    let isFullyCharged: Bool
    let cycleCount: Int
    let maxCycleCount: Int
    let healthPercent: Int
    let temperatureCelsius: Double?
    let watts: Double
    let timeRemainingMinutes: Int?

    static let empty = BatterySnapshot(
        percentage: 0, isCharging: false, isPluggedIn: false, isFullyCharged: false,
        cycleCount: 0, maxCycleCount: 1000, healthPercent: 100,
        temperatureCelsius: nil, watts: 0, timeRemainingMinutes: nil
    )

    var statusLabel: String {
        if isFullyCharged && isPluggedIn { return "Fully Charged" }
        if isCharging { return "Charging" }
        if isPluggedIn { return "On Power Adapter" }
        return "On Battery"
    }
}

// MARK: - Pure Charge Governor Decision Logic (Unit-Testable)

enum SMCAction: Equatable, Sendable {
    case none
    case enableCharging
    case pauseCharging
    case forceDischarge
}

struct ChargeGovernorPolicy: Sendable {
    static let safetyFloorPercent = 20

    /// Computes the exact SMC action to take given current battery state and user settings.
    static func decideAction(
        percentage: Int,
        isPluggedIn: Bool,
        limiterEnabled: Bool,
        limitPercent: Int,
        dischargeRequested: Bool,
        topUpRequested: Bool,
        holdACAboveLimit: Bool = false
    ) -> (action: SMCAction, shouldCancelDischarge: Bool, shouldCancelTopUp: Bool) {
        // Safety invariant: never block charging or force discharge at/below 20%.
        if percentage <= safetyFloorPercent {
            return (.enableCharging, true, false)
        }

        if !limiterEnabled {
            return (.enableCharging, true, true)
        }

        if topUpRequested {
            if percentage >= 100 {
                // Reached 100% — end Top Up and hold on AC (avoid CHIE=08 forced discharge)
                return (.enableCharging, true, true)
            }
            return (.enableCharging, true, false)
        }

        if dischargeRequested {
            if percentage <= limitPercent {
                // Discharged down to target limit — stop forced discharge and pause charging
                return (.pauseCharging, true, false)
            }
            return (isPluggedIn ? .forceDischarge : .pauseCharging, false, false)
        }

        // User explicitly clicked "Stop Discharge" while above the limit: restore AC power instead of continuing to discharge.
        if holdACAboveLimit && percentage > limitPercent {
            return (.enableCharging, false, false)
        }

        // Normal charge-limit enforcement with 2% hysteresis to avoid rapid toggle oscillation
        if percentage >= limitPercent {
            return (.pauseCharging, false, false)
        } else if percentage <= max(safetyFloorPercent, limitPercent - 2) {
            return (.enableCharging, false, false)
        } else {
            return (.none, false, false)
        }
    }
}

// MARK: - Battery Reader & SMC Helper Bridge

final class BatteryService: @unchecked Sendable {
    static let helperPath = "/usr/local/bin/macpulse-smc"

    func readBattery() -> BatterySnapshot {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return .empty }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            return .empty
        }

        let currentCap = (dict["CurrentCapacity"] as? Int) ?? 0
        let maxCap = (dict["MaxCapacity"] as? Int) ?? 100
        let percentage = maxCap > 0 ? min(100, max(0, Int(round(Double(currentCap) / Double(maxCap) * 100.0)))) : currentCap

        let rawMax = (dict["AppleRawMaxCapacity"] as? Int) ?? (dict["NominalChargeCapacity"] as? Int) ?? 0
        let designCap = (dict["DesignCapacity"] as? Int) ?? 0
        let health = (designCap > 0 && rawMax > 0)
            ? min(100, max(1, Int(round(Double(rawMax) / Double(designCap) * 100.0))))
            : 100

        let cycles = (dict["CycleCount"] as? Int) ?? 0
        let isCharging = (dict["IsCharging"] as? Bool) ?? false
        let externalConnected = (dict["ExternalConnected"] as? Bool) ?? false
        let fullyCharged = (dict["FullyCharged"] as? Bool) ?? (percentage >= 100 && externalConnected)

        // AppleSmartBattery reports Temperature in centi-Kelvin or centi-Celsius (on Apple Silicon it is centi-Celsius e.g. 2950 -> 29.5°C)
        var tempC: Double?
        if let rawTemp = dict["Temperature"] as? Int, rawTemp > 0 {
            let asC = Double(rawTemp) / 100.0
            if asC > 200 {
                tempC = asC - 273.15
            } else {
                tempC = asC
            }
        }

        let voltageMV = (dict["Voltage"] as? Int) ?? 0
        let amperageMA = (dict["InstantAmperage"] as? Int) ?? (dict["Amperage"] as? Int) ?? 0
        let watts = Double(voltageMV) * Double(amperageMA) / 1_000_000.0

        var timeRem: Int?
        if let mins = dict["TimeRemaining"] as? Int, mins > 0 && mins < 6000 {
            timeRem = mins
        }

        return BatterySnapshot(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: externalConnected,
            isFullyCharged: fullyCharged,
            cycleCount: cycles,
            maxCycleCount: 1000,
            healthPercent: health,
            temperatureCelsius: tempC,
            watts: watts,
            timeRemainingMinutes: timeRem
        )
    }

    func isHelperInstalled() -> Bool {
        guard FileManager.default.isExecutableFile(atPath: Self.helperPath) else { return false }
        let res = runHelper(args: ["status"])
        return res.exitCode == 0
    }

    @discardableResult
    func applySMCAction(_ action: SMCAction) -> (ok: Bool, error: String?) {
        let cmd: String
        switch action {
        case .none:
            return (true, nil)
        case .enableCharging:
            cmd = "charge-on"
        case .pauseCharging:
            cmd = "charge-off"
        case .forceDischarge:
            cmd = "discharge-on"
        }
        let res = runHelper(args: [cmd])
        if res.exitCode == 0 {
            return (true, nil)
        }
        let msg = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return (false, msg.isEmpty ? "Helper exited with status \(res.exitCode)" : msg)
    }

    @discardableResult
    func runMemoryPurge() -> Bool {
        runHelper(args: ["purge"]).exitCode == 0
    }

    private func runHelper(args: [String]) -> (exitCode: Int32, output: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", Self.helperPath] + args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
