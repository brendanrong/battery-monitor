import Foundation
import Testing
@testable import BatteryKit

private func reading(percent: Int, plugged: Bool = true, temperature: Double? = 30) -> BatteryReading {
    BatteryReading(
        timestamp: Date(), percent: percent, isCharging: plugged, externalConnected: plugged, fullyCharged: false,
        cycleCount: 10, designCapacityMAh: 6000, maxCapacityMAh: 5800, currentCapacityMAh: 3000,
        voltageMV: 12000, amperageMA: plugged ? 1000 : -1000, temperatureC: temperature
    )
}

@Suite struct AlertEngineTests {
    @Test func chargeAlertFiresOnceWhenCrossingUpwardWhilePlugged() {
        var engine = AlertEngine()
        let settings = AlertSettings(chargeThreshold: 80)
        #expect(engine.evaluate(reading(percent: 78), settings: settings).isEmpty)
        #expect(engine.evaluate(reading(percent: 79), settings: settings).isEmpty)
        #expect(engine.evaluate(reading(percent: 80), settings: settings) == [.chargeReached(percent: 80, threshold: 80)])
        #expect(engine.evaluate(reading(percent: 81), settings: settings).isEmpty)
    }

    @Test func chargeAlertDoesNotFireOnFirstReadingAboveThreshold() {
        var engine = AlertEngine()
        #expect(engine.evaluate(reading(percent: 95), settings: AlertSettings()).isEmpty)
    }

    @Test func chargeAlertFiresAgainAfterDroppingBelowAndRecharging() {
        var engine = AlertEngine()
        let settings = AlertSettings(chargeThreshold: 80)
        _ = engine.evaluate(reading(percent: 79), settings: settings)
        #expect(engine.evaluate(reading(percent: 80), settings: settings).count == 1)
        _ = engine.evaluate(reading(percent: 79, plugged: false), settings: settings)
        #expect(engine.evaluate(reading(percent: 80), settings: settings).count == 1)
    }

    @Test func chargeAlertNeedsThePlugAndTheSwitch() {
        var unplugged = AlertEngine()
        _ = unplugged.evaluate(reading(percent: 79, plugged: false), settings: AlertSettings())
        #expect(unplugged.evaluate(reading(percent: 80, plugged: false), settings: AlertSettings()).isEmpty)

        var disabled = AlertEngine()
        let off = AlertSettings(chargeAlertEnabled: false)
        _ = disabled.evaluate(reading(percent: 79), settings: off)
        #expect(disabled.evaluate(reading(percent: 80), settings: off).isEmpty)
    }

    @Test func customThresholdIsRespected() {
        var engine = AlertEngine()
        let settings = AlertSettings(chargeThreshold: 60)
        _ = engine.evaluate(reading(percent: 59), settings: settings)
        #expect(engine.evaluate(reading(percent: 61), settings: settings) == [.chargeReached(percent: 61, threshold: 60)])
    }

    @Test func heatAlertFiresOnceThenRearmsAfterCooling() {
        var engine = AlertEngine()
        let settings = AlertSettings(chargeAlertEnabled: false, temperatureThresholdC: 40)
        #expect(engine.evaluate(reading(percent: 50, temperature: 39.9), settings: settings).isEmpty)
        #expect(engine.evaluate(reading(percent: 50, temperature: 40.2), settings: settings) == [.tooHot(temperatureC: 40.2, threshold: 40)])
        #expect(engine.evaluate(reading(percent: 50, temperature: 41), settings: settings).isEmpty)
        // Cooling a little is not enough to rearm.
        #expect(engine.evaluate(reading(percent: 50, temperature: 39), settings: settings).isEmpty)
        #expect(engine.evaluate(reading(percent: 50, temperature: 40.5), settings: settings).isEmpty)
        // Cooling two degrees under the threshold rearms it.
        #expect(engine.evaluate(reading(percent: 50, temperature: 37.5), settings: settings).isEmpty)
        #expect(engine.evaluate(reading(percent: 50, temperature: 40.1), settings: settings).count == 1)
    }

    @Test func heatAlertRespectsTheSwitchAndMissingTemperature() {
        var engine = AlertEngine()
        let off = AlertSettings(chargeAlertEnabled: false, temperatureAlertEnabled: false, temperatureThresholdC: 40)
        #expect(engine.evaluate(reading(percent: 50, temperature: 45), settings: off).isEmpty)
        #expect(engine.evaluate(reading(percent: 50, temperature: nil), settings: AlertSettings()).isEmpty)
    }

    @Test func alertTextIsPlain() {
        #expect(BatteryAlert.chargeReached(percent: 80, threshold: 80).title == "Battery reached 80%")
        #expect(BatteryAlert.tooHot(temperatureC: 41.26, threshold: 40).body == "Battery is at 41.3 °C, above your 40 °C alert.")
    }
}

final class FakeLimitBackend: ChargeLimitBackend {
    var supported = true
    var options = [80, 85, 90, 95, 100]
    var limit = 100
    var calls: [String] = []
    /// When set, the backend accepts a limit but silently keeps this value, like a clamped setting.
    var stuckAt: Int?
    var failure: ChargeLimitError?

    func isSupported() -> Bool { supported }
    func availableLimits() throws -> [Int] { options }
    func currentLimit() throws -> Int { limit }
    func setLimit(_ percent: Int) throws {
        calls.append("set \(percent)")
        if let failure { throw failure }
        limit = stuckAt ?? percent
    }
    func disable() throws {
        calls.append("disable")
        if let failure { throw failure }
        limit = stuckAt ?? 100
    }
}

@Suite struct ChargeLimitControllerTests {
    @Test func reportsStateFromBackend() throws {
        let backend = FakeLimitBackend()
        backend.limit = 85
        let state = try ChargeLimitController(backend: backend).state()
        #expect(state == ChargeLimitState(supported: true, limit: 85, options: [80, 85, 90, 95, 100]))
        #expect(state.isLimited)
    }

    @Test func offIsAlwaysOffered() throws {
        let backend = FakeLimitBackend()
        backend.options = [90, 80]
        #expect(try ChargeLimitController(backend: backend).state().options == [80, 90, 100])
    }

    @Test func appliesAnOfferedLimit() throws {
        let backend = FakeLimitBackend()
        try ChargeLimitController(backend: backend).apply(80)
        #expect(backend.limit == 80)
        #expect(backend.calls == ["set 80"])
    }

    @Test func oneHundredTurnsTheLimitOff() throws {
        let backend = FakeLimitBackend()
        backend.limit = 80
        try ChargeLimitController(backend: backend).apply(100)
        #expect(backend.limit == 100)
        #expect(backend.calls == ["disable"])
    }

    @Test func rejectsValuesMacOSDoesNotOffer() {
        let backend = FakeLimitBackend()
        let controller = ChargeLimitController(backend: backend)
        for bad in [0, 50, 79, 83, 101, -5] {
            #expect(throws: ChargeLimitError.invalidValue(bad, allowed: [80, 85, 90, 95, 100])) {
                try controller.apply(bad)
            }
        }
        #expect(backend.calls.isEmpty)
        #expect(backend.limit == 100)
    }

    @Test func unsupportedMacNeverTouchesTheBackend() throws {
        let backend = FakeLimitBackend()
        backend.supported = false
        let controller = ChargeLimitController(backend: backend)
        #expect(try controller.state() == ChargeLimitState(supported: false, limit: 100, options: []))
        #expect(throws: ChargeLimitError.unsupported) { try controller.apply(80) }
        #expect(backend.calls.isEmpty)
    }

    @Test func reportsWhenMacOSKeepsADifferentLimit() {
        let backend = FakeLimitBackend()
        backend.stuckAt = 90
        #expect(throws: ChargeLimitError.notApplied(expected: 80, actual: 90)) {
            try ChargeLimitController(backend: backend).apply(80)
        }
    }

    @Test func passesBackendFailuresThrough() {
        let backend = FakeLimitBackend()
        backend.failure = .backend("connection interrupted")
        #expect(throws: ChargeLimitError.backend("connection interrupted")) {
            try ChargeLimitController(backend: backend).apply(80)
        }
        #expect(backend.limit == 100)
    }
}

@Suite struct HistoryStoreTests {
    private func temporaryStore() -> HistoryStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("battery-monitor-tests-\(UUID().uuidString)")
        return HistoryStore(url: directory.appendingPathComponent("nested/history.jsonl"))
    }

    private func sample(_ t: Double, pct: Int = 50) -> HistorySample {
        HistorySample(t: t, pct: pct, watts: -12.5, tempC: 31.2, charging: false, plugged: false)
    }

    @Test func appendsAndLoadsInOrder() throws {
        let store = temporaryStore()
        #expect(store.load().isEmpty)
        try store.append(sample(1000, pct: 50))
        try store.append(sample(1060, pct: 49))
        try store.append(sample(1120, pct: 48))
        #expect(store.load().map(\.pct) == [50, 49, 48])
        #expect(store.load(since: Date(timeIntervalSince1970: 1060)).map(\.pct) == [49, 48])
    }

    @Test func oneLinePerSample() throws {
        let store = temporaryStore()
        try store.append(sample(1000))
        try store.append(sample(1060))
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)
        #expect(text.hasSuffix("\n"))
    }

    @Test func pruneDropsOldSamplesOnly() throws {
        let store = temporaryStore()
        for t in stride(from: 1000.0, through: 1300.0, by: 60.0) { try store.append(sample(t)) }
        let removed = try store.prune(olderThan: Date(timeIntervalSince1970: 1120))
        #expect(removed == 2)
        #expect(store.load().map(\.t) == [1120, 1180, 1240, 1300])
        #expect(try store.prune(olderThan: Date(timeIntervalSince1970: 1120)) == 0)
    }

    @Test func skipsCorruptLines() throws {
        let store = temporaryStore()
        try store.append(sample(1000))
        let handle = try FileHandle(forWritingTo: store.url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n".utf8))
        try handle.close()
        try store.append(sample(1060))
        #expect(store.load().count == 2)
    }

    @Test func sampleFromReadingRoundsToOneDecimal() {
        let reading = BatteryReading(
            timestamp: Date(timeIntervalSince1970: 5000), percent: 97, isCharging: true, externalConnected: true,
            fullyCharged: false, cycleCount: 164, designCapacityMAh: 6249, maxCapacityMAh: 5923,
            currentCapacityMAh: 5687, voltageMV: 13157, amperageMA: 1541, temperatureC: 36.4567
        )
        let sample = HistorySample(reading)
        #expect(sample.t == 5000)
        #expect(sample.pct == 97)
        #expect(sample.watts == 20.3)
        #expect(sample.tempC == 36.5)
        #expect(sample.charging && sample.plugged)
    }
}
