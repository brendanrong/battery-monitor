import Foundation

public struct HistorySample: Codable, Equatable, Sendable {
    /// Seconds since 1970.
    public var t: Double
    public var pct: Int
    /// Power into the battery in watts. Negative while discharging.
    public var watts: Double
    public var tempC: Double?
    public var charging: Bool
    public var plugged: Bool

    public init(t: Double, pct: Int, watts: Double, tempC: Double?, charging: Bool, plugged: Bool) {
        self.t = t
        self.pct = pct
        self.watts = watts
        self.tempC = tempC
        self.charging = charging
        self.plugged = plugged
    }

    public init(_ reading: BatteryReading) {
        self.init(
            t: reading.timestamp.timeIntervalSince1970,
            pct: reading.percent,
            watts: (reading.batteryPowerW * 10).rounded() / 10,
            tempC: reading.temperatureC.map { ($0 * 10).rounded() / 10 },
            charging: reading.isCharging,
            plugged: reading.externalConnected
        )
    }

    public var date: Date { Date(timeIntervalSince1970: t) }
}

/// Append-only log of samples, one JSON object per line.
public final class HistoryStore {
    public let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(url: URL) {
        self.url = url
    }

    /// `BATTERY_MONITOR_HISTORY` overrides the location, for tests and screenshots.
    public static func defaultURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["BATTERY_MONITOR_HISTORY"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("BatteryMonitor/history.jsonl")
    }

    public func append(_ sample: HistorySample) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var line = try encoder.encode(sample)
        line.append(0x0A)
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
    }

    public func load(since: Date = .distantPast) -> [HistorySample] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let cutoff = since.timeIntervalSince1970
        return text.split(separator: "\n").compactMap { line in
            guard let sample = try? decoder.decode(HistorySample.self, from: Data(line.utf8)) else { return nil }
            return sample.t >= cutoff ? sample : nil
        }
    }

    /// Drops samples older than the cutoff. Returns how many were removed.
    @discardableResult
    public func prune(olderThan cutoff: Date) throws -> Int {
        let all = load()
        let kept = all.filter { $0.t >= cutoff.timeIntervalSince1970 }
        guard kept.count != all.count else { return 0 }
        var data = Data()
        for sample in kept {
            data.append(try encoder.encode(sample))
            data.append(0x0A)
        }
        try data.write(to: url, options: .atomic)
        return all.count - kept.count
    }
}
