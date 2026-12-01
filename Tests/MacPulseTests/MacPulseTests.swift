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
        XCTAssertEqual(toppedUp.action, .pauseCharging)
        XCTAssertTrue(toppedUp.shouldCancelTopUp)

        // Stopping discharge above limit restores AC instead of continuing to discharge
        let stoppedAboveLimit = ChargeGovernorPolicy.decideAction(
            percentage: 95,
            isPluggedIn: true,
            limiterEnabled: true,
            limitPercent: 80,
            dischargeRequested: false,
            topUpRequested: false,
            holdACAboveLimit: true
        )
        XCTAssertEqual(stoppedAboveLimit.action, .enableCharging)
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
}
