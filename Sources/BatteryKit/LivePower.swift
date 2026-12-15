import Foundation

/// Power figures from the Mac's own sensors, which change about once a second.
/// macOS copies the same figures into the battery's registry entry only every half minute or so,
/// so anything read from there lags. Reading the sensors needs no special rights.
public struct LivePower: Equatable, Sendable {
    /// Power coming in from the adapter, in watts.
    public var adapterW: Double
    /// Power into the battery, in watts. Negative while the battery is supplying power.
    public var batteryW: Double

    /// The adapter sensor (`PDTR`) and the battery sensor (`SBAP`), both in watts.
    /// The battery sensor counts power leaving the battery as positive, the opposite of the rest of the app.
    /// Returns nil for a value no Mac could produce, so a bad read falls back to the slower figures.
    public init?(adapterSensorW: Double, batterySensorW: Double) {
        guard adapterSensorW.isFinite, batterySensorW.isFinite,
              adapterSensorW > -1, adapterSensorW < 500, abs(batterySensorW) < 500 else { return nil }
        adapterW = max(0, adapterSensorW)
        batteryW = batterySensorW == 0 ? 0 : -batterySensorW
    }
}

public extension BatteryReading {
    /// The same reading with its three power figures replaced by live ones.
    /// What the Mac uses is what comes in less what goes into the battery, which is how macOS works it out too.
    func applying(_ live: LivePower) -> BatteryReading {
        var copy = self
        let powerIn = Int((live.adapterW * 1000).rounded())
        let battery = Int((live.batteryW * 1000).rounded())
        copy.systemPowerInMW = powerIn
        copy.batteryTelemetryMW = battery
        copy.systemLoadMW = powerIn - battery
        return copy
    }
}
