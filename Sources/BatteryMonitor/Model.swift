import BatteryKit
import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import Observation
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor @Observable
final class BatteryModel {
    static let shared = BatteryModel()

    var reading: BatteryReading?
    var samples: [HistorySample] = []
    var limit: ChargeLimitState?
    var limitMessage: String?
    var limitBusy = false
    var settings: AppSettings
    var state: AppState
    /// The health figure macOS shows in System Settings.
    var macOSHealth: Int?
    var apps: [AppEnergy] = []
    var keepAwake: KeepAwakeSession?
    var keepAwakeMessage: String?
    var launchAtLogin = false
    var launchAtLoginMessage: String?
    /// Whether the panel and the dashboard are on screen. Animations run only while they are.
    private(set) var panelVisible = false
    private(set) var dashboardVisible = false

    @ObservationIgnored private let source = LiveBatterySource()
    @ObservationIgnored private let history = HistoryStore(url: HistoryStore.defaultURL())
    @ObservationIgnored private let limiter = ChargeLimitController(backend: PowerUIChargeLimitBackend())
    @ObservationIgnored private let settingsFile = JSONFile<AppSettings>(url: AppPaths.settings)
    @ObservationIgnored private let stateFile = JSONFile<AppState>(url: AppPaths.state)
    @ObservationIgnored private let energy = EnergySampler()
    @ObservationIgnored private var alerts = AlertEngine()
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var sampleTimer: Timer?
    @ObservationIgnored private var energyTimer: Timer?
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var lastPrune = Date.distantPast
    @ObservationIgnored private var lastHealthRead = Date.distantPast
    @ObservationIgnored private var stateStamp: Date?
    @ObservationIgnored private var settingsStamp: Date?
    @ObservationIgnored private var mayPrompt = false
    /// Counts limit changes, so a limit read that started before a change is not applied after it.
    @ObservationIgnored private var limitGeneration = 0

    private static let chartWindow: TimeInterval = 24 * 3600
    private static let retention: TimeInterval = 7 * 24 * 3600

    init() {
        settings = settingsFile.load(fallback: AppSettings())
        state = stateFile.load(fallback: AppState())
        settingsStamp = Self.stamp(AppPaths.settings)
        stateStamp = Self.stamp(AppPaths.state)
    }

    var toppingUp: Bool { state.topUp.active }

    // MARK: Lifecycle

    /// Starts live monitoring. Used by the menu bar app only.
    func start(promptForNotifications: Bool) {
        mayPrompt = promptForNotifications
        loadHistory()
        refresh()
        refreshLimit()
        refreshHealth()
        scheduleRefresh()
        // History gets its own one-minute timer, so samples land a minute apart whatever the refresh rate is.
        recordSample()
        let sampler = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.everyMinute() }
        }
        sampler.tolerance = 1
        RunLoop.main.add(sampler, forMode: .common)
        sampleTimer = sampler
        watchPowerSource()
        if LoginItem.available { launchAtLogin = LoginItem.enabled }
        if promptForNotifications, settings.alerts.chargeAlertEnabled || settings.alerts.temperatureAlertEnabled {
            Notifier.requestAuthorization()
        }
    }

    /// One synchronous read of everything, with no timers, alerts or history writes. Used by the command-line modes.
    func loadOnce(includeHealth: Bool) {
        reading = source.read()
        limit = try? limiter.state()
        if includeHealth { macOSHealth = SystemHealth.read() }
        loadHistory()
    }

    var temperatureSources: (pack: Double?, smc: Double?) {
        (source.packTemperature(), source.smcTemperature())
    }

    /// Readings refresh every second while the panel or the dashboard is open, and every 10 seconds otherwise.
    func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        scheduleRefresh()
        if visible {
            refresh()
            refreshLimit()
        }
    }

    func setDashboardVisible(_ visible: Bool) {
        dashboardVisible = visible
        scheduleRefresh()
        energyTimer?.invalidate()
        energyTimer = nil
        guard visible else { return }
        refresh()
        refreshLimit()
        _ = energy.sample()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.apps = self.energy.sample()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        energyTimer = timer
    }

    private func scheduleRefresh() {
        let interval: TimeInterval = panelVisible || dashboardVisible ? 1 : 10
        if let refreshTimer, refreshTimer.timeInterval == interval { return }
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func watchPowerSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let model = Unmanaged<BatteryModel>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in
                model.refresh()
                // The registry can lag the notification by a moment, so read once more.
                try? await Task.sleep(for: .seconds(2))
                model.refresh()
            }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSource = source
    }

    // MARK: Readings

    func refresh() {
        syncFromDisk()
        guard let new = source.read() else { return }
        reading = new
        Trace.reading(new)
        for alert in alerts.evaluate(new, settings: settings.alerts) {
            Notifier.post(alert)
        }
        // Not while a limit change is on its way to macOS: the limit held here is the old one until it returns.
        if let limit, !limitBusy {
            let (topUp, action) = TopUpPolicy.onReading(state.topUp, plugged: new.externalConnected, currentLimit: limit.limit)
            if topUp != state.topUp {
                state.topUp = topUp
                saveState()
            }
            if case let .setLimit(percent) = action { applyLimit(percent) }
        }
        if let session = keepAwake,
           let end = KeepAwakePolicy.shouldEnd(session, now: new.timestamp, percent: new.percent, plugged: new.externalConnected, settings: settings.keepAwake) {
            stopKeepAwake(because: end)
        }
        runDueTasks(now: new.timestamp)
    }

    private func everyMinute() {
        refresh()
        recordSample()
        refreshLimit()
        let now = Date()
        if now.timeIntervalSince(lastHealthRead) > 6 * 3600 { refreshHealth() }
        if now.timeIntervalSince(lastPrune) > 24 * 3600 {
            lastPrune = now
            _ = try? history.prune(olderThan: now.addingTimeInterval(-Self.retention))
        }
    }

    private func recordSample() {
        guard let reading else { return }
        let sample = HistorySample(reading)
        try? history.append(sample)
        samples.append(sample)
        let cutoff = reading.timestamp.addingTimeInterval(-Self.chartWindow)
        samples.removeAll { $0.date < cutoff }
    }

    private func loadHistory() {
        samples = history.load(since: Date().addingTimeInterval(-Self.chartWindow))
    }

    private func refreshHealth() {
        lastHealthRead = Date()
        Task.detached(priority: .utility) {
            guard let health = SystemHealth.read() else { return }
            await MainActor.run { self.macOSHealth = health }
        }
    }

    // MARK: Charge limit and Top Up

    func refreshLimit() {
        let limiter = limiter
        let generation = limitGeneration
        Task.detached(priority: .utility) {
            guard let state = try? limiter.state() else { return }
            await MainActor.run {
                // A limit change began while this read was under way: what it read is already out of date.
                guard generation == self.limitGeneration, !self.limitBusy else { return }
                self.limit = state
                // Tasks wait for the limit to be known. Run any that are due now that it is.
                self.runDueTasks(now: Date())
            }
        }
    }

    /// The limit the user picks by hand. It ends any top up, since the choice is newer.
    func setLimit(_ percent: Int) {
        syncFromDisk()
        if state.topUp.active {
            state.topUp.active = false
            saveState()
        }
        applyLimit(percent)
    }

    func startTopUp() {
        syncFromDisk()
        guard let limit else { return }
        let (topUp, action) = TopUpPolicy.start(state.topUp, currentLimit: limit.limit, plugged: reading?.externalConnected ?? false)
        state.topUp = topUp
        saveState()
        if case let .setLimit(percent) = action { applyLimit(percent) }
    }

    func stopTopUp() {
        syncFromDisk()
        let (topUp, action) = TopUpPolicy.stop(state.topUp)
        state.topUp = topUp
        saveState()
        if case let .setLimit(percent) = action { applyLimit(percent) }
    }

    private func applyLimit(_ percent: Int, then: (@MainActor (String?) -> Void)? = nil) {
        limitBusy = true
        limitGeneration += 1
        limitMessage = nil
        let limiter = limiter
        Task.detached(priority: .userInitiated) {
            let message: String?
            do {
                try limiter.apply(percent)
                message = nil
            } catch {
                message = error.localizedDescription
            }
            let state = try? limiter.state()
            await MainActor.run {
                self.limitBusy = false
                self.limitMessage = message
                if let state { self.limit = state }
                then?(message)
            }
        }
    }

    // MARK: Keep awake

    /// Holds the Mac awake for the given minutes, or until stopped when `minutes` is nil.
    func startKeepAwake(minutes: Int?) {
        guard let reading else { return }
        guard KeepAwakePolicy.canStart(percent: reading.percent, plugged: reading.externalConnected, settings: settings.keepAwake) else {
            keepAwakeMessage = settings.keepAwake.stopWhenUnplugged && !reading.externalConnected
                ? "Keep awake is set to stop when unplugged. Plug in first."
                : "The battery is at or below \(settings.keepAwake.stopBelowPercent)%, so keep awake would end at once."
            return
        }
        releaseAssertion()
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Battery Monitor: keep awake" as CFString, &id
        )
        guard result == kIOReturnSuccess else {
            keepAwakeMessage = "macOS refused the keep awake request."
            return
        }
        assertion = id
        let now = Date()
        keepAwake = KeepAwakeSession(startedAt: now, endsAt: minutes.map { now.addingTimeInterval(Double($0) * 60) })
        keepAwakeMessage = nil
    }

    func stopKeepAwake(because end: KeepAwakeEnd? = nil) {
        releaseAssertion()
        keepAwake = nil
        keepAwakeMessage = end?.explanation
    }

    private func releaseAssertion() {
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }

    // MARK: Schedule

    func addTask(_ task: ScheduledTask) {
        syncFromDisk()
        state.tasks.append(task)
        saveState()
    }

    func removeTask(_ id: UUID) {
        syncFromDisk()
        state.tasks.removeAll { $0.id == id }
        saveState()
    }

    func setTask(_ id: UUID, enabled: Bool) {
        syncFromDisk()
        guard let index = state.tasks.firstIndex(where: { $0.id == id }) else { return }
        state.tasks[index].enabled = enabled
        saveState()
    }

    private func runDueTasks(now: Date) {
        // Tasks wait until the current limit is known, so one that is due at launch is not judged on a blank.
        guard limit != nil, !limitBusy else { return }
        syncFromDisk()
        let due = ScheduleEngine.due(state.tasks, now: now, calendar: .current)
        guard !due.isEmpty else { return }
        for task in due {
            if let index = state.tasks.firstIndex(where: { $0.id == task.id }) {
                state.tasks[index].lastRun = now
            }
            let summary = task.summary
            switch task.action {
            case let .setLimit(percent):
                if state.topUp.active { state.topUp.active = false }
                applyLimit(percent) { [weak self] message in self?.record(summary, at: now, outcome: message ?? "Done") }
            case .topUp:
                guard let limit, limit.isLimited else {
                    record(summary, at: now, outcome: "Skipped: no charge limit is set")
                    continue
                }
                let (topUp, action) = TopUpPolicy.start(state.topUp, currentLimit: limit.limit, plugged: reading?.externalConnected ?? false)
                state.topUp = topUp
                if case let .setLimit(percent) = action {
                    applyLimit(percent) { [weak self] message in self?.record(summary, at: now, outcome: message ?? "Done") }
                } else {
                    record(summary, at: now, outcome: "Already topping up")
                }
            }
        }
        saveState()
    }

    private func record(_ summary: String, at date: Date, outcome: String) {
        syncFromDisk()
        state.runs.insert(ScheduleRun(taskSummary: summary, at: date, outcome: outcome), at: 0)
        state.runs = Array(state.runs.prefix(30))
        saveState()
    }

    // MARK: Settings

    func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in
                self.syncFromDisk()
                self.settings[keyPath: keyPath] = newValue
                try? self.settingsFile.save(self.settings)
                self.settingsStamp = Self.stamp(AppPaths.settings)
                if self.mayPrompt, self.settings.alerts.chargeAlertEnabled || self.settings.alerts.temperatureAlertEnabled {
                    Notifier.requestAuthorization()
                }
            }
        )
    }

    private func saveState() {
        try? stateFile.save(state)
        stateStamp = Self.stamp(AppPaths.state)
    }

    /// The command line and the Shortcuts actions change the saved files while the app runs. Pick those up.
    /// This runs on every refresh and before every change the app makes itself, so the app never saves over
    /// a change it has not read.
    private func syncFromDisk() {
        let stateNow = Self.stamp(AppPaths.state)
        if stateNow != stateStamp {
            stateStamp = stateNow
            let loaded = stateFile.load(fallback: state)
            if loaded != state {
                state = loaded
                // Whoever changed the state probably changed the limit too. Read it now, so the top up rules
                // below are not applied against the limit from before.
                if let current = try? limiter.state() { limit = current }
            }
        }
        let settingsNow = Self.stamp(AppPaths.settings)
        if settingsNow != settingsStamp {
            settingsStamp = settingsNow
            settings = settingsFile.load(fallback: settings)
        }
    }

    private static func stamp(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
            launchAtLoginMessage = nil
        } catch {
            launchAtLoginMessage = "Could not change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = LoginItem.enabled
    }
}

/// Notifications only work from the app bundle, so every call is a no-op when run as a bare binary.
enum Notifier {
    static var available: Bool { Bundle.main.bundleIdentifier != nil }

    static func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(_ alert: BatteryAlert) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

enum LoginItem {
    static var available: Bool { Bundle.main.bundleIdentifier != nil }
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
