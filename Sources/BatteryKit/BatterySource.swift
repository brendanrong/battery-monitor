import Foundation
import IOKit

/// Reads the live battery from the IO registry.
public final class LiveBatterySource {
    private let smc = SMCReader()

    public init() {}

    static func properties(ofService name: String) -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = properties?.takeRetainedValue() as? [String: Any]
        else { return nil }
        return dictionary
    }

    public func rawProperties() -> [String: Any]? {
        Self.properties(ofService: "AppleSmartBattery")
    }

    /// Temperature the battery pack's own gauge reports, in degrees Celsius.
    public func packTemperature() -> Double? {
        guard let pack = Self.properties(ofService: "AppleSmartBatteryPack"),
              let data = pack["BatteryData"] as? [String: Any],
              let hundredths = BatteryParser.signedInt(data["Temperature"]), hundredths > 0
        else { return nil }
        return Double(hundredths) / 100
    }

    /// Temperature from the SMC's battery cell sensors. A second, independent source.
    public func smcTemperature() -> Double? {
        smc?.batteryTemperature()
    }

    /// Adapter and battery power from the sensors, or nil on a Mac that does not have them.
    public func livePower() -> LivePower? {
        smc?.livePower()
    }

    public func read() -> BatteryReading? {
        guard let properties = rawProperties(), var reading = BatteryParser.parse(properties) else { return nil }
        if reading.temperatureC == nil {
            reading.temperatureC = packTemperature() ?? smcTemperature()
        }
        // The registry's power figures can be half a minute old. The sensors are current.
        if let live = livePower() {
            reading = reading.applying(live)
        }
        return reading
    }
}

/// The battery health figure macOS shows in System Settings. macOS smooths it, so it is steadier than
/// the measured capacity, and only `system_profiler` exposes it. Reading it takes about a second.
public enum SystemHealth {
    public static func parse(_ json: Data) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let entries = root["SPPowerDataType"] as? [[String: Any]]
        else { return nil }
        for entry in entries {
            if let health = entry["sppower_battery_health_info"] as? [String: Any],
               let text = health["sppower_battery_health_maximum_capacity"] as? String,
               let value = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) {
                return value
            }
        }
        return nil
    }

    public static func read() -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parse(data)
    }
}
