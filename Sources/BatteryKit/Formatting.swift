import Foundation

/// Text shown in the menu bar and the panel. Kept here so it can be tested without a screen.
public enum BatteryText {
    public static func menuBarTitle(_ reading: BatteryReading?) -> String {
        guard let reading else { return "--%" }
        return "\(reading.percent)%"
    }

    public static func symbolName(_ reading: BatteryReading?) -> String {
        guard let reading else { return "battery.0percent" }
        if reading.state == .charging { return "battery.100percent.bolt" }
        switch reading.percent {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    public static func stateName(_ state: PowerState) -> String {
        switch state {
        case .charging: return "Charging"
        case .onBattery: return "On battery"
        case .pluggedNotCharging: return "Plugged in, not charging"
        case .full: return "Fully charged"
        }
    }

    /// The line under the percentage: what is happening and how long it will take.
    public static func detailLine(_ reading: BatteryReading, limit: ChargeLimitState?) -> String {
        switch reading.state {
        case .charging:
            if let minutes = reading.timeRemainingMinutes {
                let target = (limit?.isLimited ?? false) ? "\(limit!.limit)%" : "full"
                return "\(duration(minutes: minutes)) to \(target)"
            }
            return "Working out time to full"
        case .onBattery:
            if let minutes = reading.timeRemainingMinutes { return "\(duration(minutes: minutes)) left" }
            return "Working out time left"
        case .pluggedNotCharging:
            if let limit, limit.isLimited, reading.percent >= limit.limit {
                return "Holding at the \(limit.limit)% limit"
            }
            return "Running on the adapter"
        case .full:
            return "Running on the adapter"
        }
    }

    public static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        if rest == 0 { return "\(hours) h" }
        return "\(hours) h \(rest) min"
    }

    public static func watts(_ value: Double, signed: Bool = false) -> String {
        let rounded = (value * 10).rounded() / 10
        if signed, rounded > 0 { return String(format: "+%.1f W", rounded) }
        if rounded == 0 { return "0 W" }
        return String(format: "%.1f W", rounded)
    }

    public static func milliampHours(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
