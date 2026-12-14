import Foundation

// MARK: - Top Up

/// Top Up lifts the charge limit to 100% once, and puts the old limit back when the Mac is unplugged.
public struct TopUpState: Codable, Equatable, Sendable {
    public var active: Bool
    public var previousLimit: Int
    /// Whether the Mac has been on the adapter since the top up began. Unplugging only ends a top up
    /// after that, so one started while unplugged waits for the next charge instead of ending at once.
    public var pluggedSinceStart: Bool

    public init(active: Bool = false, previousLimit: Int = 100, pluggedSinceStart: Bool = false) {
        self.active = active
        self.previousLimit = previousLimit
        self.pluggedSinceStart = pluggedSinceStart
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        active = try values.decodeIfPresent(Bool.self, forKey: .active) ?? false
        previousLimit = try values.decodeIfPresent(Int.self, forKey: .previousLimit) ?? 100
        pluggedSinceStart = try values.decodeIfPresent(Bool.self, forKey: .pluggedSinceStart) ?? false
    }
}

public enum TopUpAction: Equatable, Sendable {
    case none
    case setLimit(Int)
}

public enum TopUpPolicy {
    /// Starting does nothing when there is no limit to lift, or when a top up is already running.
    /// `plugged` is whether the Mac is on the adapter right now.
    public static func start(_ state: TopUpState, currentLimit: Int, plugged: Bool) -> (TopUpState, TopUpAction) {
        guard !state.active, currentLimit < 100 else { return (state, .none) }
        return (TopUpState(active: true, previousLimit: currentLimit, pluggedSinceStart: plugged), .setLimit(100))
    }

    public static func stop(_ state: TopUpState) -> (TopUpState, TopUpAction) {
        guard state.active else { return (state, .none) }
        return (TopUpState(active: false, previousLimit: state.previousLimit), .setLimit(state.previousLimit))
    }

    /// Called on every reading. Unplugging after a spell on the adapter ends the top up.
    /// A limit set by hand in the meantime wins.
    public static func onReading(_ state: TopUpState, plugged: Bool, currentLimit: Int) -> (TopUpState, TopUpAction) {
        guard state.active else { return (state, .none) }
        if currentLimit < 100 {
            return (TopUpState(active: false, previousLimit: state.previousLimit), .none)
        }
        if plugged {
            var seen = state
            seen.pluggedSinceStart = true
            return (seen, .none)
        }
        return state.pluggedSinceStart ? stop(state) : (state, .none)
    }
}

/// Sets the limit and runs a top up, keeping the saved top up state in step.
/// The command line and the Shortcuts actions both go through this.
public struct ChargeActions: Sendable {
    public enum Failure: Error, Equatable, LocalizedError {
        case noLimitToLift

        public var errorDescription: String? {
            "No charge limit is set, so there is nothing to top up past."
        }
    }

    private let controller: ChargeLimitController
    private let stateFile: JSONFile<AppState>

    public init(controller: ChargeLimitController, stateFile: JSONFile<AppState>) {
        self.controller = controller
        self.stateFile = stateFile
    }

    public func state() throws -> ChargeLimitState {
        let state = try controller.state()
        guard state.supported else { throw ChargeLimitError.unsupported }
        return state
    }

    public var topUp: TopUpState {
        stateFile.load(fallback: AppState()).topUp
    }

    /// A limit set by hand ends any top up.
    @discardableResult
    public func setLimit(_ percent: Int) throws -> ChargeLimitState {
        try controller.apply(percent)
        var saved = stateFile.load(fallback: AppState())
        if saved.topUp.active {
            saved.topUp.active = false
            try stateFile.save(saved)
        }
        return try state()
    }

    @discardableResult
    public func startTopUp(plugged: Bool) throws -> TopUpState {
        let current = try state()
        var saved = stateFile.load(fallback: AppState())
        guard current.isLimited || saved.topUp.active else { throw Failure.noLimitToLift }
        let (topUp, action) = TopUpPolicy.start(saved.topUp, currentLimit: current.limit, plugged: plugged)
        if case let .setLimit(percent) = action { try controller.apply(percent) }
        saved.topUp = topUp
        try stateFile.save(saved)
        return topUp
    }

    @discardableResult
    public func stopTopUp() throws -> TopUpState {
        var saved = stateFile.load(fallback: AppState())
        let (topUp, action) = TopUpPolicy.stop(saved.topUp)
        if case let .setLimit(percent) = action { try controller.apply(percent) }
        saved.topUp = topUp
        try stateFile.save(saved)
        return topUp
    }
}

// MARK: - Keep awake

public struct KeepAwakeSettings: Codable, Equatable, Sendable {
    /// Let the Mac sleep again once the battery falls to this level.
    public var stopBelowPercent: Int
    public var stopWhenUnplugged: Bool

    public init(stopBelowPercent: Int = 20, stopWhenUnplugged: Bool = false) {
        self.stopBelowPercent = stopBelowPercent
        self.stopWhenUnplugged = stopWhenUnplugged
    }
}

public struct KeepAwakeSession: Equatable, Sendable {
    public var startedAt: Date
    /// Nil means until stopped by hand.
    public var endsAt: Date?

    public init(startedAt: Date, endsAt: Date?) {
        self.startedAt = startedAt
        self.endsAt = endsAt
    }
}

public enum KeepAwakeEnd: String, Equatable, Sendable {
    case timeUp, lowBattery, unplugged

    public var explanation: String {
        switch self {
        case .timeUp: return "Keep awake ended: the time is up."
        case .lowBattery: return "Keep awake ended: the battery is low."
        case .unplugged: return "Keep awake ended: the Mac was unplugged."
        }
    }
}

public enum KeepAwakePolicy {
    public static func canStart(percent: Int, plugged: Bool, settings: KeepAwakeSettings) -> Bool {
        if settings.stopWhenUnplugged, !plugged { return false }
        return plugged || percent > settings.stopBelowPercent
    }

    public static func shouldEnd(
        _ session: KeepAwakeSession, now: Date, percent: Int, plugged: Bool, settings: KeepAwakeSettings
    ) -> KeepAwakeEnd? {
        if let endsAt = session.endsAt, now >= endsAt { return .timeUp }
        if !plugged, settings.stopWhenUnplugged { return .unplugged }
        if !plugged, percent <= settings.stopBelowPercent { return .lowBattery }
        return nil
    }
}

// MARK: - Schedule

public struct ScheduledTask: Codable, Identifiable, Equatable, Sendable {
    public enum Action: Codable, Equatable, Sendable {
        case setLimit(Int)
        case topUp
    }

    public enum Repeat: Codable, Equatable, Sendable {
        case daily
        case weekdays
        /// Calendar weekday numbers: 1 is Sunday, 7 is Saturday.
        case weekly(Set<Int>)
    }

    public var id: UUID
    public var action: Action
    public var repeats: Repeat
    public var hour: Int
    public var minute: Int
    public var enabled: Bool
    public var createdAt: Date
    public var lastRun: Date?

    public init(
        id: UUID = UUID(), action: Action, repeats: Repeat, hour: Int, minute: Int,
        enabled: Bool = true, createdAt: Date, lastRun: Date? = nil
    ) {
        self.id = id
        self.action = action
        self.repeats = repeats
        self.hour = hour
        self.minute = minute
        self.enabled = enabled
        self.createdAt = createdAt
        self.lastRun = lastRun
    }

    public var summary: String {
        let what: String
        switch action {
        case let .setLimit(percent): what = percent >= 100 ? "Turn the charge limit off" : "Set the charge limit to \(percent)%"
        case .topUp: what = "Top up to 100%"
        }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let when: String
        switch repeats {
        case .daily: when = "Every day"
        case .weekdays: when = "Weekdays"
        case let .weekly(days): when = days.sorted().compactMap { (1...7).contains($0) ? names[$0 - 1] : nil }.joined(separator: ", ")
        }
        return "\(what) · \(when) at \(String(format: "%02d:%02d", hour, minute))"
    }
}

public struct ScheduleRun: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var taskSummary: String
    public var at: Date
    public var outcome: String

    public init(id: UUID = UUID(), taskSummary: String, at: Date, outcome: String) {
        self.id = id
        self.taskSummary = taskSummary
        self.at = at
        self.outcome = outcome
    }
}

public enum ScheduleEngine {
    /// A missed task still runs if the Mac comes back within this long.
    public static let catchUpWindow: TimeInterval = 24 * 3600

    static func matches(_ task: ScheduledTask, weekday: Int) -> Bool {
        switch task.repeats {
        case .daily: return true
        case .weekdays: return (2...6).contains(weekday)
        case let .weekly(days): return days.contains(weekday)
        }
    }

    private static func occurrence(of task: ScheduledTask, onDayOf date: Date, calendar: Calendar) -> Date? {
        guard let time = calendar.date(bySettingHour: task.hour, minute: task.minute, second: 0, of: date) else { return nil }
        return matches(task, weekday: calendar.component(.weekday, from: time)) ? time : nil
    }

    public static func mostRecentOccurrence(of task: ScheduledTask, atOrBefore now: Date, calendar: Calendar) -> Date? {
        for daysBack in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: -daysBack, to: now),
                  let time = occurrence(of: task, onDayOf: day, calendar: calendar), time <= now
            else { continue }
            return time
        }
        return nil
    }

    public static func nextOccurrence(of task: ScheduledTask, after now: Date, calendar: Calendar) -> Date? {
        for daysAhead in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: daysAhead, to: now),
                  let time = occurrence(of: task, onDayOf: day, calendar: calendar), time > now
            else { continue }
            return time
        }
        return nil
    }

    /// Tasks whose latest scheduled time has passed and has not been run yet.
    /// A task never fires for a time before it was created.
    public static func due(_ tasks: [ScheduledTask], now: Date, calendar: Calendar) -> [ScheduledTask] {
        tasks.filter { task in
            guard task.enabled, let time = mostRecentOccurrence(of: task, atOrBefore: now, calendar: calendar) else { return false }
            return time > (task.lastRun ?? task.createdAt) && now.timeIntervalSince(time) <= catchUpWindow
        }
    }
}

// MARK: - Saved settings and state

public struct AppSettings: Codable, Equatable, Sendable {
    public var alerts: AlertSettings
    public var menuBarShowsPercent: Bool
    public var menuBarShowsPower: Bool
    public var menuBarShowsTemperature: Bool
    public var keepAwake: KeepAwakeSettings

    public init(
        alerts: AlertSettings = AlertSettings(), menuBarShowsPercent: Bool = true, menuBarShowsPower: Bool = false,
        menuBarShowsTemperature: Bool = false, keepAwake: KeepAwakeSettings = KeepAwakeSettings()
    ) {
        self.alerts = alerts
        self.menuBarShowsPercent = menuBarShowsPercent
        self.menuBarShowsPower = menuBarShowsPower
        self.menuBarShowsTemperature = menuBarShowsTemperature
        self.keepAwake = keepAwake
    }

    /// Missing keys fall back to defaults, so a settings file from an older version still loads.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        alerts = try values.decodeIfPresent(AlertSettings.self, forKey: .alerts) ?? defaults.alerts
        menuBarShowsPercent = try values.decodeIfPresent(Bool.self, forKey: .menuBarShowsPercent) ?? defaults.menuBarShowsPercent
        menuBarShowsPower = try values.decodeIfPresent(Bool.self, forKey: .menuBarShowsPower) ?? defaults.menuBarShowsPower
        menuBarShowsTemperature = try values.decodeIfPresent(Bool.self, forKey: .menuBarShowsTemperature) ?? defaults.menuBarShowsTemperature
        keepAwake = try values.decodeIfPresent(KeepAwakeSettings.self, forKey: .keepAwake) ?? defaults.keepAwake
    }
}

public struct AppState: Codable, Equatable, Sendable {
    public var topUp: TopUpState
    public var tasks: [ScheduledTask]
    public var runs: [ScheduleRun]

    public init(topUp: TopUpState = TopUpState(), tasks: [ScheduledTask] = [], runs: [ScheduleRun] = []) {
        self.topUp = topUp
        self.tasks = tasks
        self.runs = runs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        topUp = try values.decodeIfPresent(TopUpState.self, forKey: .topUp) ?? TopUpState()
        tasks = try values.decodeIfPresent([ScheduledTask].self, forKey: .tasks) ?? []
        runs = try values.decodeIfPresent([ScheduleRun].self, forKey: .runs) ?? []
    }
}

public enum AppPaths {
    /// `BATTERY_MONITOR_HOME` moves every saved file, for tests and for the verify script.
    public static var directory: URL {
        if let override = ProcessInfo.processInfo.environment["BATTERY_MONITOR_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("BatteryMonitor")
    }

    public static var settings: URL { directory.appendingPathComponent("settings.json") }
    public static var state: URL { directory.appendingPathComponent("state.json") }
}

/// Loads and saves one value as a JSON file. A missing or unreadable file gives the fallback.
public struct JSONFile<Value: Codable>: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load(fallback: Value) -> Value {
        guard let data = try? Data(contentsOf: url) else { return fallback }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode(Value.self, from: data)) ?? fallback
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
