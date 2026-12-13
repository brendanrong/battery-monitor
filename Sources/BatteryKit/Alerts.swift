import Foundation

public struct AlertSettings: Codable, Equatable, Sendable {
    public var chargeAlertEnabled: Bool
    public var chargeThreshold: Int
    public var temperatureAlertEnabled: Bool
    public var temperatureThresholdC: Double

    public init(
        chargeAlertEnabled: Bool = true, chargeThreshold: Int = 80,
        temperatureAlertEnabled: Bool = true, temperatureThresholdC: Double = 40
    ) {
        self.chargeAlertEnabled = chargeAlertEnabled
        self.chargeThreshold = chargeThreshold
        self.temperatureAlertEnabled = temperatureAlertEnabled
        self.temperatureThresholdC = temperatureThresholdC
    }
}

public enum BatteryAlert: Equatable, Sendable {
    case chargeReached(percent: Int, threshold: Int)
    case tooHot(temperatureC: Double, threshold: Double)

    public var title: String {
        switch self {
        case let .chargeReached(_, threshold): return "Battery reached \(threshold)%"
        case .tooHot: return "Battery is running hot"
        }
    }

    public var body: String {
        switch self {
        case let .chargeReached(percent, _):
            return "Charge is at \(percent)%. You can unplug now."
        case let .tooHot(temperature, threshold):
            return String(format: "Battery is at %.1f °C, above your %.0f °C alert.", temperature, threshold)
        }
    }
}

/// Decides when a reading should raise an alert. Each alert fires once per crossing.
public struct AlertEngine: Sendable {
    private var lastPercent: Int?
    private var hotLatched = false
    /// Degrees the battery must cool below the threshold before the heat alert can fire again.
    public static let temperatureRearmGap = 2.0

    public init() {}

    public mutating func evaluate(_ reading: BatteryReading, settings: AlertSettings) -> [BatteryAlert] {
        var alerts: [BatteryAlert] = []

        if settings.chargeAlertEnabled, reading.externalConnected,
           let last = lastPercent, last < settings.chargeThreshold, reading.percent >= settings.chargeThreshold {
            alerts.append(.chargeReached(percent: reading.percent, threshold: settings.chargeThreshold))
        }
        lastPercent = reading.percent

        if let temperature = reading.temperatureC {
            if temperature >= settings.temperatureThresholdC {
                if settings.temperatureAlertEnabled, !hotLatched {
                    alerts.append(.tooHot(temperatureC: temperature, threshold: settings.temperatureThresholdC))
                }
                hotLatched = true
            } else if temperature < settings.temperatureThresholdC - Self.temperatureRearmGap {
                hotLatched = false
            }
        }
        return alerts
    }
}
