import Darwin
import Foundation

/// Power one app is using, added up over its helper processes.
public struct AppEnergy: Equatable, Sendable, Identifiable {
    public var name: String
    public var watts: Double
    public var pids: [Int32]

    public var id: String { name }

    public init(name: String, watts: Double, pids: [Int32]) {
        self.name = name
        self.watts = watts
        self.pids = pids
    }
}

public enum EnergyRanking {
    /// Turns two readings of each process's energy counter (in nanojoules) into watts.
    public static func watts(previous: [Int32: UInt64], current: [Int32: UInt64], seconds: Double) -> [Int32: Double] {
        guard seconds > 0 else { return [:] }
        var result: [Int32: Double] = [:]
        for (pid, now) in current {
            // A process that started in between has no earlier reading. One whose counter went backwards was replaced.
            guard let before = previous[pid], now >= before else { continue }
            result[pid] = Double(now - before) / 1_000_000_000 / seconds
        }
        return result
    }

    /// The app a process belongs to: the outermost `.app` in its path, or the file name for plain tools.
    public static func appName(forExecutablePath path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if let bundle = parts.first(where: { $0.hasSuffix(".app") }) {
            return String(bundle.dropLast(4))
        }
        return parts.last ?? path
    }

    /// Adds processes up by app, drops anything under the minimum, and returns the biggest users first.
    public static func group(_ processes: [(pid: Int32, path: String, watts: Double)], minimumWatts: Double, limit: Int) -> [AppEnergy] {
        var totals: [String: AppEnergy] = [:]
        for process in processes where process.watts > 0 {
            let name = appName(forExecutablePath: process.path)
            var entry = totals[name] ?? AppEnergy(name: name, watts: 0, pids: [])
            entry.watts += process.watts
            entry.pids.append(process.pid)
            totals[name] = entry
        }
        return totals.values
            .filter { $0.watts >= minimumWatts }
            .sorted { $0.watts == $1.watts ? $0.name < $1.name : $0.watts > $1.watts }
            .prefix(limit)
            .map { $0 }
    }
}

/// Reads each process's energy counter. Only this user's processes are readable, which needs no admin rights.
public final class EnergySampler {
    private var previous: [Int32: UInt64] = [:]
    private var previousTime: Date?

    public init() {}

    /// Power per app since the last call. The first call only sets the baseline and returns nothing.
    public func sample(minimumWatts: Double = 0.5, limit: Int = 6, now: Date = Date()) -> [AppEnergy] {
        let current = Self.readCounters()
        defer {
            previous = current
            previousTime = now
        }
        guard let previousTime else { return [] }
        let watts = EnergyRanking.watts(previous: previous, current: current, seconds: now.timeIntervalSince(previousTime))
        let processes = watts.map { (pid: $0.key, path: Self.path(of: $0.key), watts: $0.value) }
        return EnergyRanking.group(processes, minimumWatts: minimumWatts, limit: limit)
    }

    static func readCounters() -> [Int32: UInt64] {
        var pids = [Int32](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard count > 0 else { return [:] }
        var counters: [Int32: UInt64] = [:]
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            if status == 0 { counters[pid] = info.ri_energy_nj }
        }
        return counters
    }

    static func path(of pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : "pid \(pid)"
    }
}
