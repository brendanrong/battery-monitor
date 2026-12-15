import Foundation
import Testing
@testable import BatteryKit

@Suite struct LivePowerTests {
    private func reading(plugged: Bool, powerIn: Int?, load: Int?, battery: Int?) -> BatteryReading {
        BatteryReading(
            timestamp: Date(), percent: 80, isCharging: false, externalConnected: plugged, fullyCharged: false,
            cycleCount: 10, designCapacityMAh: 6000, maxCapacityMAh: 5800, currentCapacityMAh: 3000,
            voltageMV: 12000, amperageMA: 0, systemPowerInMW: powerIn, systemLoadMW: load, batteryTelemetryMW: battery
        )
    }

    /// Values seen on this Mac while charging: adapter 57.77 W, battery sensor -41.01 W, macOS's own load figure 16.76 W.
    @Test func chargingSensorValuesBecomePowerIntoTheBattery() throws {
        let live = try #require(LivePower(adapterSensorW: 57.77, batterySensorW: -41.01))
        #expect(live.adapterW == 57.77)
        #expect(live.batteryW == 41.01)
        let flow = PowerFlow(reading(plugged: true, powerIn: 1, load: 1, battery: 1).applying(live))
        #expect(flow.mode == .charging)
        #expect(abs(flow.macW - 16.76) < 0.001)
    }

    /// Values seen on this Mac above an 80% limit: adapter 0.39 W, battery sensor +37.85 W.
    @Test func aPositiveBatterySensorMeansTheBatteryIsSupplyingPower() throws {
        let live = try #require(LivePower(adapterSensorW: 0.39, batterySensorW: 37.85))
        #expect(live.batteryW == -37.85)
        let flow = PowerFlow(reading(plugged: true, powerIn: 60000, load: 20000, battery: 40000).applying(live))
        #expect(flow.mode == .onBattery)
        #expect(abs(flow.macW - 38.24) < 0.001)
    }

    @Test func theThreeFiguresAlwaysAddUp() throws {
        for (adapter, battery) in [(86.264, -18.2), (0.0, 22.7), (29.6, 8.2), (62.0, -0.2), (0.4, 0.0)] {
            let live = try #require(LivePower(adapterSensorW: adapter, batterySensorW: battery))
            let applied = reading(plugged: true, powerIn: nil, load: nil, battery: nil).applying(live)
            #expect(applied.systemPowerInMW! == applied.systemLoadMW! + applied.batteryTelemetryMW!)
            #expect(applied.batteryPowerW == Double(applied.batteryTelemetryMW!) / 1000)
        }
    }

    @Test func onlyThePowerFiguresChange() throws {
        let before = reading(plugged: true, powerIn: 5, load: 3, battery: 2)
        var after = before.applying(try #require(LivePower(adapterSensorW: 10, batterySensorW: -4)))
        #expect(after.systemPowerInMW == 10000 && after.batteryTelemetryMW == 4000 && after.systemLoadMW == 6000)
        after.systemPowerInMW = 5; after.systemLoadMW = 3; after.batteryTelemetryMW = 2
        #expect(after == before)
    }

    @Test func aSensorValueNoMacCouldProduceIsRefused() {
        #expect(LivePower(adapterSensorW: .nan, batterySensorW: 0) == nil)
        #expect(LivePower(adapterSensorW: 10, batterySensorW: .infinity) == nil)
        #expect(LivePower(adapterSensorW: 600, batterySensorW: 0) == nil)
        #expect(LivePower(adapterSensorW: 10, batterySensorW: -700) == nil)
        #expect(LivePower(adapterSensorW: -5, batterySensorW: 0) == nil)
        // A hair under zero is sensor noise on an unplugged Mac, and counts as nothing coming in.
        #expect(LivePower(adapterSensorW: -0.02, batterySensorW: 12)?.adapterW == 0)
    }

    @Test func aDrawnValueGlidesToItsTargetAndStopsThere() {
        // No time passed: nothing moves.
        #expect(PowerFlow.eased(10, toward: 50, elapsed: 0) == 10)
        // A quarter of a second covers about 63% of the way.
        #expect(abs(PowerFlow.eased(10, toward: 50, elapsed: 0.25) - 35.28) < 0.01)
        // Frame by frame it only ever moves toward the target, never past it, and lands on it within two seconds.
        var value = 10.0
        for _ in 0..<48 {
            let next = PowerFlow.eased(value, toward: 50, elapsed: 1.0 / 24)
            #expect(next >= value && next <= 50)
            value = next
        }
        #expect(value == 50)
        // Downward too.
        #expect(abs(PowerFlow.eased(50, toward: 10, elapsed: 0.25) - 24.72) < 0.01)
        #expect(PowerFlow.eased(10.01, toward: 10, elapsed: 0.04) == 10)
    }

    @Test func sensorFloatsAreLittleEndian() {
        // 57.77 as a 32-bit float is 0x4267147B.
        let value = SMCReader.Value(type: "flt ", bytes: [0x7B, 0x14, 0x67, 0x42])
        #expect(abs((SMCReader.decodeFloat(value) ?? 0) - 57.77) < 0.0001)
        #expect(SMCReader.decodeFloat(SMCReader.Value(type: "ui16", bytes: [0, 1])) == nil)
        #expect(SMCReader.decodeFloat(SMCReader.Value(type: "flt ", bytes: [0, 1])) == nil)
    }
}
