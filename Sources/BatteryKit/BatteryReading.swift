import Foundation

public enum PowerState: String, Codable, Sendable {
    case charging
    case onBattery
    case pluggedNotCharging
    case full
}

/// One snapshot of the battery, in plain units.
public struct BatteryReading: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var percent: Int
    public var isCharging: Bool
    public var externalConnected: Bool
    public var fullyCharged: Bool
    public var cycleCount: Int
    public var designCycleCount: Int?
    public var designCapacityMAh: Int
    public var maxCapacityMAh: Int
    public var currentCapacityMAh: Int
    public var voltageMV: Int
    /// Positive while charging, negative while discharging.
    public var amperageMA: Int
    public var timeRemainingMinutes: Int?
    public var adapterWatts: Int?
    public var systemPowerInMW: Int?
    public var systemLoadMW: Int?
    /// Battery power in milliwatts, from the live sensors or else macOS's power telemetry. Negative while discharging.
    public var batteryTelemetryMW: Int?
    public var temperatureC: Double?

    public init(
        timestamp: Date, percent: Int, isCharging: Bool, externalConnected: Bool, fullyCharged: Bool,
        cycleCount: Int, designCycleCount: Int? = nil, designCapacityMAh: Int, maxCapacityMAh: Int,
        currentCapacityMAh: Int, voltageMV: Int, amperageMA: Int, timeRemainingMinutes: Int? = nil,
        adapterWatts: Int? = nil, systemPowerInMW: Int? = nil, systemLoadMW: Int? = nil,
        batteryTelemetryMW: Int? = nil, temperatureC: Double? = nil
    ) {
        self.timestamp = timestamp
        self.percent = percent
        self.isCharging = isCharging
        self.externalConnected = externalConnected
        self.fullyCharged = fullyCharged
        self.cycleCount = cycleCount
        self.designCycleCount = designCycleCount
        self.designCapacityMAh = designCapacityMAh
        self.maxCapacityMAh = maxCapacityMAh
        self.currentCapacityMAh = currentCapacityMAh
        self.voltageMV = voltageMV
        self.amperageMA = amperageMA
        self.timeRemainingMinutes = timeRemainingMinutes
        self.adapterWatts = adapterWatts
        self.systemPowerInMW = systemPowerInMW
        self.systemLoadMW = systemLoadMW
        self.batteryTelemetryMW = batteryTelemetryMW
        self.temperatureC = temperatureC
    }

    /// Maximum capacity as the battery measures it right now, against design capacity.
    /// It drifts by a point or two with charge and temperature. The steadier figure macOS shows
    /// in System Settings comes from `SystemHealth`.
    public var measuredCapacityPercent: Int {
        guard designCapacityMAh > 0 else { return 0 }
        return min(100, maxCapacityMAh * 100 / designCapacityMAh)
    }

    /// Power into the battery in watts. Negative while discharging.
    /// The live sensor figure, or macOS's power telemetry, is used when present, because it is measured
    /// together with adapter power and system load: the three add up. Voltage times current is the fallback.
    public var batteryPowerW: Double {
        if let batteryTelemetryMW { return Double(batteryTelemetryMW) / 1000 }
        return Double(voltageMV) * Double(amperageMA) / 1_000_000
    }

    public var state: PowerState {
        if !externalConnected { return .onBattery }
        // At 100% macOS can keep reporting a trickle charge. That is a full battery, not one still charging.
        if fullyCharged || percent >= 100 { return .full }
        if isCharging { return .charging }
        return .pluggedNotCharging
    }
}

/// Turns the AppleSmartBattery registry dictionary into a `BatteryReading`.
public enum BatteryParser {
    public static func parse(_ d: [String: Any], now: Date = Date()) -> BatteryReading? {
        let data = d["BatteryData"] as? [String: Any] ?? [:]
        func int(_ key: String) -> Int? { signedInt(d[key]) ?? signedInt(data[key]) }

        guard let percent = int("CurrentCapacity") else { return nil }

        let adapter = d["AdapterDetails"] as? [String: Any] ?? [:]
        let telemetry = d["PowerTelemetryData"] as? [String: Any] ?? [:]
        let external = bool(d["ExternalConnected"]) ?? false

        var remaining = int("TimeRemaining")
        if remaining == 65535 || remaining == 0 { remaining = nil }

        var watts = signedInt(adapter["Watts"])
        if watts == 0 || !external { watts = nil }

        // Older Macs publish Temperature in hundredths of a degree Celsius. Newer ones do not publish it here.
        let temperature = int("Temperature").map { Double($0) / 100 }

        return BatteryReading(
            timestamp: now,
            percent: percent,
            isCharging: bool(d["IsCharging"]) ?? false,
            externalConnected: external,
            fullyCharged: bool(d["FullyCharged"]) ?? false,
            cycleCount: int("CycleCount") ?? 0,
            designCycleCount: int("DesignCycleCount9C"),
            designCapacityMAh: int("DesignCapacity") ?? 0,
            maxCapacityMAh: int("AppleRawMaxCapacity") ?? int("FullChargeCapacity") ?? 0,
            currentCapacityMAh: int("AppleRawCurrentCapacity") ?? int("RemainingCapacity") ?? 0,
            voltageMV: int("Voltage") ?? int("AppleRawBatteryVoltage") ?? 0,
            amperageMA: int("Amperage") ?? int("InstantAmperage") ?? 0,
            timeRemainingMinutes: remaining,
            adapterWatts: watts,
            systemPowerInMW: signedInt(telemetry["SystemPowerIn"]),
            systemLoadMW: signedInt(telemetry["SystemLoad"]),
            batteryTelemetryMW: signedInt(telemetry["BatteryPower"]),
            temperatureC: temperature
        )
    }

    /// The registry sometimes stores a negative current as a wrapped unsigned 64-bit number.
    static func signedInt(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return Int(Int64(bitPattern: n.uint64Value))
    }

    static func bool(_ value: Any?) -> Bool? {
        (value as? NSNumber)?.boolValue
    }
}
