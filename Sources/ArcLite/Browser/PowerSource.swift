import Foundation
import IOKit.ps

/// Power source state for power-aware tab lifecycle decisions.
enum PowerSource {
    /// True while the Mac is running on battery power (not from a wall adapter).
    /// Desktops and Macs without a battery report false.
    static var isOnBattery: Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        let descriptions = list.compactMap {
            IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]
        }
        return isOnBattery(descriptions: descriptions)
    }

    /// Pure check over IOPSCopyPowerSourcesInfo descriptions: on battery when any source
    /// reports `Battery Power` as its state. Charging from AC reports `AC Power`.
    static func isOnBattery(descriptions: [[String: Any]]) -> Bool {
        descriptions.contains { ($0[kIOPSPowerSourceStateKey as String] as? String) == kIOPSBatteryPowerValue }
    }
}
