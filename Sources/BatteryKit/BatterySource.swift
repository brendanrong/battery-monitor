import Foundation
import IOKit

public protocol BatterySource {
    func read() -> BatteryReading?
}

/// Reads the live battery from the IO registry, and temperature from the SMC.
public final class LiveBatterySource: BatterySource {
    private let smc = SMCReader()

    public init() {}

    public func rawProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = properties?.takeRetainedValue() as? [String: Any]
        else { return nil }
        return dictionary
    }

    public func read() -> BatteryReading? {
        guard let properties = rawProperties(), var reading = BatteryParser.parse(properties) else { return nil }
        if reading.temperatureC == nil {
            reading.temperatureC = smc?.batteryTemperature()
        }
        return reading
    }
}
