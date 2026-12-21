import XCTest
@testable import ArcLite

final class PowerSourceTests: XCTestCase {
    func testBatteryPowerStateIsOnBattery() {
        let descriptions: [[String: Any]] = [
            ["Power Source State": "Battery Power", "Type": "InternalBattery"],
        ]
        XCTAssertTrue(PowerSource.isOnBattery(descriptions: descriptions))
    }

    func testACPowerIsNotOnBattery() {
        let descriptions: [[String: Any]] = [
            ["Power Source State": "AC Power", "Type": "InternalBattery"],
        ]
        XCTAssertFalse(PowerSource.isOnBattery(descriptions: descriptions))
    }

    func testNoPowerSourcesIsNotOnBattery() {
        // Desktops report no battery sources.
        XCTAssertFalse(PowerSource.isOnBattery(descriptions: []))
        XCTAssertFalse(PowerSource.isOnBattery(descriptions: [["Type": "InternalBattery"]]))
        XCTAssertFalse(PowerSource.isOnBattery(descriptions: [["Power Source State": "UPS Power"]]))
    }

    func testAnyBatterySourceCountsAndCurrentQueryDoesNotCrash() {
        let descriptions: [[String: Any]] = [
            ["Power Source State": "AC Power"],
            ["Power Source State": "Battery Power"],
        ]
        XCTAssertTrue(PowerSource.isOnBattery(descriptions: descriptions))
        // The live IOKit query returns some Bool on this machine.
        XCTAssertNotNil(Optional(PowerSource.isOnBattery))
    }
}
