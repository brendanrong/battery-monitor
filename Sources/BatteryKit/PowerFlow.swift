import Foundation

/// Where the power is going right now, as the streams a flow diagram draws.
public struct PowerFlow: Equatable, Sendable {
    public enum Mode: String, Sendable {
        /// The adapter runs the Mac and charges the battery.
        case charging
        /// The adapter runs the Mac. The battery rests.
        case holding
        /// The battery runs the Mac.
        case onBattery
        /// The adapter cannot keep up, so the battery covers the rest.
        case chargerTooWeak
    }

    public enum Node: String, Sendable {
        case adapter, battery, mac
    }

    public struct Stream: Equatable, Sendable {
        public var from: Node
        public var to: Node
        public var watts: Double
    }

    public var mode: Mode
    /// Power arriving from the adapter.
    public var adapterW: Double
    /// Power into the battery. Negative when the battery is supplying power.
    public var batteryW: Double
    /// Power the Mac itself is using.
    public var macW: Double
    public var streams: [Stream]

    /// A battery flow smaller than this is treated as resting. A full battery on the adapter trickles about a watt either way.
    public static let restingBand = 1.5

    public init(adapterW: Double, batteryW: Double, plugged: Bool) {
        let adapter = plugged ? max(0, adapterW) : 0
        self.adapterW = adapter
        self.batteryW = batteryW
        if adapter < Self.restingBand {
            mode = .onBattery
            macW = max(0, adapter - batteryW)
            streams = [Stream(from: .battery, to: .mac, watts: macW)]
        } else if batteryW >= Self.restingBand {
            mode = .charging
            macW = max(0, adapter - batteryW)
            streams = [
                Stream(from: .adapter, to: .battery, watts: batteryW),
                Stream(from: .adapter, to: .mac, watts: macW),
            ]
        } else if batteryW <= -Self.restingBand {
            mode = .chargerTooWeak
            macW = adapter - batteryW
            streams = [
                Stream(from: .adapter, to: .mac, watts: adapter),
                Stream(from: .battery, to: .mac, watts: -batteryW),
            ]
        } else {
            // The battery is resting, give or take a trickle too small to draw. The Mac's figure still counts it,
            // so it stays equal to the system load macOS reports.
            mode = .holding
            macW = max(0, adapter - batteryW)
            streams = [Stream(from: .adapter, to: .mac, watts: macW)]
        }
    }

    public init(_ reading: BatteryReading) {
        let battery = reading.batteryPowerW
        let adapter: Double
        if let powerIn = reading.systemPowerInMW {
            adapter = Double(powerIn) / 1000
        } else {
            // Older Macs do not report adapter power. Rebuild it from what the Mac and the battery take.
            adapter = Double(reading.systemLoadMW ?? 0) / 1000 + max(battery, 0)
        }
        self.init(adapterW: adapter, batteryW: battery, plugged: reading.externalConnected)
    }

    /// The power one unit of drawn height stands for is fixed, so the same wattage always looks the same.
    public static let fullScaleWatts = 90.0

    /// Drawn thickness for streams of the given watts, in the same unit as `available`.
    /// Thickness is proportional to watts. `available` stands for `fullScaleWatts`, or for the total when
    /// more than that is flowing. A stream fades in over its first watt, and never draws thinner than `minimum`.
    public static func streamThickness(watts: [Double], available: Double, minimum: Double = 3) -> [Double] {
        let total = max(watts.reduce(0, +), fullScaleWatts)
        return watts.map { value in
            guard value > 0 else { return 0 }
            return max(value / total * available, minimum * min(1, value))
        }
    }

    public func watts(from: Node, to: Node) -> Double {
        streams.first { $0.from == from && $0.to == to }?.watts ?? 0
    }

    /// One step of a drawn value gliding toward its target: about two thirds of the way in a quarter of a second,
    /// and exactly on the target once it is within a fiftieth of a watt.
    public static func eased(_ shown: Double, toward target: Double, elapsed: Double, timeConstant: Double = 0.25) -> Double {
        guard elapsed > 0 else { return shown }
        let next = target + (shown - target) * exp(-elapsed / timeConstant)
        return abs(next - target) < 0.02 ? target : next
    }

    /// Plugged in, yet the battery is doing the work. macOS does this itself when the charge is above
    /// the limit, to bring it down. It is not the battery resting.
    public func batteryRunsMacWhilePlugged(_ reading: BatteryReading) -> Bool {
        reading.externalConnected && mode == .onBattery && macW >= Self.restingBand
    }
}

public extension BatteryReading {
    /// Charge as the battery itself counts it, which usually sits a little under what macOS shows.
    var hardwarePercent: Int? {
        guard maxCapacityMAh > 0 else { return nil }
        return min(100, Int((Double(currentCapacityMAh) / Double(maxCapacityMAh) * 100).rounded()))
    }
}

public extension BatteryText {
    /// One or two plain sentences saying what the battery is doing and why.
    static func statusSentence(_ reading: BatteryReading, limit: ChargeLimitState?, toppingUp: Bool) -> String {
        let flow = PowerFlow(reading)
        let limited = limit?.isLimited == true
        let target = limited ? limit!.limit : 100
        if flow.batteryRunsMacWhilePlugged(reading) {
            if limited, reading.percent > target {
                return "The charge is above your \(target)% limit, so macOS is running your Mac from the battery until it comes down to \(target)%."
            }
            return "Plugged in, but the adapter is supplying almost nothing, so the battery is running your Mac."
        }
        switch reading.state {
        case .onBattery:
            let left = reading.timeRemainingMinutes.map { " About \(duration(minutes: $0)) left at this rate." } ?? ""
            let waiting = toppingUp ? " The top up starts when you plug in." : ""
            return "Running on the battery.\(left)\(waiting)"
        case .charging:
            if flow.mode == .chargerTooWeak {
                return "The charger cannot keep up, so the battery is covering \(watts(-flow.batteryW)). The charge will drop while this lasts."
            }
            let time = reading.timeRemainingMinutes.map { " About \(duration(minutes: $0)) to go." } ?? ""
            if toppingUp {
                return "Topping up to 100%.\(time) The limit returns when you unplug."
            }
            return limited ? "Charging to your \(target)% limit.\(time)" : "Charging to 100%.\(time)"
        case .full:
            if toppingUp {
                return "Topped up to 100%. The limit returns when you unplug."
            }
            return "Fully charged. Your Mac is running on the adapter and the battery is resting."
        case .pluggedNotCharging:
            if flow.mode == .chargerTooWeak {
                return "The charger cannot keep up, so the battery is covering \(watts(-flow.batteryW)). The charge will drop while this lasts."
            }
            if limited, reading.percent >= target {
                return "Holding at your \(target)% limit. Your Mac is running on the adapter and the battery is resting."
            }
            return "Charging is paused. Your Mac is running on the adapter and the battery is resting."
        }
    }

    /// One short name for the state, for Shortcuts.
    static func stateName(_ reading: BatteryReading, toppingUp: Bool) -> String {
        let flow = PowerFlow(reading)
        if flow.mode == .chargerTooWeak { return "Charger too weak" }
        if flow.batteryRunsMacWhilePlugged(reading) { return "On battery while plugged in" }
        switch reading.state {
        case .onBattery: return "On battery"
        case .charging: return toppingUp ? "Topping up" : "Charging"
        case .full: return "Full"
        case .pluggedNotCharging: return "Holding"
        }
    }

    /// Menu bar text: the charge, and optionally battery power and temperature.
    static func menuBarTitle(_ reading: BatteryReading?, showPercent: Bool, showPower: Bool, showTemperature: Bool) -> String {
        guard let reading else { return "--%" }
        var parts: [String] = []
        if showPercent { parts.append("\(reading.percent)%") }
        if showPower { parts.append(watts(reading.batteryPowerW, signed: true)) }
        if showTemperature, let temperature = reading.temperatureC { parts.append(String(format: "%.0f°", temperature)) }
        return parts.joined(separator: "  ")
    }
}
