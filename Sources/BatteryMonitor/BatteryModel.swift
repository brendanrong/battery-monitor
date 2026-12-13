import BatteryKit
import Foundation
import IOKit.ps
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
    var settings: AlertSettings
    var launchAtLogin = false
    var launchAtLoginMessage: String?

    @ObservationIgnored private let source = LiveBatterySource()
    @ObservationIgnored private let history = HistoryStore(url: HistoryStore.defaultURL())
    @ObservationIgnored private let limiter = ChargeLimitController(backend: PowerUIChargeLimitBackend())
    @ObservationIgnored private var engine = AlertEngine()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastSample = Date.distantPast
    @ObservationIgnored private var powerSource: CFRunLoopSource?

    private static let settingsKey = "alertSettings"
    private static let sampleInterval: TimeInterval = 60
    private static let chartWindow: TimeInterval = 24 * 3600
    private static let retention: TimeInterval = 7 * 24 * 3600

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(AlertSettings.self, from: data) {
            settings = saved
        } else {
            settings = AlertSettings()
        }
    }

    // MARK: Lifecycle

    /// Starts live monitoring. Used by the menu bar app only.
    func start(promptForNotifications: Bool) {
        _ = try? history.prune(olderThan: Date().addingTimeInterval(-Self.retention))
        loadHistory()
        refresh()
        refreshLimit()
        schedule(interval: 10)
        watchPowerSource()
        if LoginItem.available { launchAtLogin = LoginItem.enabled }
        if promptForNotifications, settings.chargeAlertEnabled || settings.temperatureAlertEnabled {
            Notifier.requestAuthorization()
        }
    }

    /// One synchronous read of everything, with no timers, alerts or history writes. Used by the command-line modes.
    func loadOnce() {
        reading = source.read()
        limit = try? limiter.state()
        loadHistory()
    }

    /// The panel refreshes every 2 seconds while open, and every 10 seconds otherwise.
    func setPanelVisible(_ visible: Bool) {
        schedule(interval: visible ? 2 : 10)
        if visible {
            refresh()
            refreshLimit()
        }
    }

    private func schedule(interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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
        guard let new = source.read() else { return }
        reading = new
        for alert in engine.evaluate(new, settings: settings) {
            Notifier.post(alert)
        }
        if new.timestamp.timeIntervalSince(lastSample) >= Self.sampleInterval {
            lastSample = new.timestamp
            let sample = HistorySample(new)
            try? history.append(sample)
            samples.append(sample)
            let cutoff = new.timestamp.addingTimeInterval(-Self.chartWindow)
            samples.removeAll { $0.date < cutoff }
            refreshLimit()
        }
    }

    private func loadHistory() {
        samples = history.load(since: Date().addingTimeInterval(-Self.chartWindow))
        if let last = samples.last { lastSample = last.date }
    }

    // MARK: Charge limit

    func refreshLimit() {
        let limiter = limiter
        Task.detached(priority: .utility) {
            guard let state = try? limiter.state() else { return }
            await MainActor.run { self.limit = state }
        }
    }

    func setLimit(_ percent: Int) {
        guard !limitBusy else { return }
        limitBusy = true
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
                self.refresh()
            }
        }
    }

    // MARK: Settings

    func binding<Value>(_ keyPath: WritableKeyPath<AlertSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in
                self.settings[keyPath: keyPath] = newValue
                self.saveSettings()
            }
        )
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
        if settings.chargeAlertEnabled || settings.temperatureAlertEnabled {
            Notifier.requestAuthorization()
        }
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
