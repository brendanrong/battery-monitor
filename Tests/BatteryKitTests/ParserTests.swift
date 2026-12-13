import Foundation
import Testing
@testable import BatteryKit

func fixture(_ name: String) throws -> [String: Any] {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "plist", subdirectory: "Fixtures"))
    let object = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
    return try #require(object as? [String: Any])
}

@Suite struct ParserTests {
    @Test func chargingCaptureFromThisMac() throws {
        let reading = try #require(BatteryParser.parse(try fixture("charging")))
        #expect(reading.percent == 97)
        #expect(reading.state == .charging)
        #expect(reading.isCharging)
        #expect(reading.externalConnected)
        #expect(!reading.fullyCharged)
        #expect(reading.cycleCount == 164)
        #expect(reading.designCycleCount == 1000)
        #expect(reading.designCapacityMAh == 6249)
        #expect(reading.maxCapacityMAh == 5923)
        #expect(reading.currentCapacityMAh == 5687)
        #expect(reading.measuredCapacityPercent == 94)
        #expect(reading.voltageMV == 13157)
        #expect(reading.amperageMA == 1541)
        #expect(reading.batteryTelemetryMW == 17243)
        #expect(reading.batteryPowerW == 17.243)
        #expect(reading.timeRemainingMinutes == 18)
        #expect(reading.adapterWatts == 90)
        #expect(reading.systemPowerInMW == 80364)
        #expect(reading.systemLoadMW == 63121)
        #expect(reading.temperatureC == nil)
    }

    @Test func dischargingCaptureFromThisMac() throws {
        let reading = try #require(BatteryParser.parse(try fixture("discharging")))
        #expect(reading.percent == 100)
        #expect(reading.state == .onBattery)
        #expect(!reading.externalConnected)
        #expect(reading.amperageMA == -3708)
        #expect(reading.voltageMV == 12693)
        #expect(reading.batteryPowerW == -39.765)
        #expect(reading.timeRemainingMinutes == 87)
        #expect(reading.adapterWatts == nil)
        #expect(BatteryText.statusSentence(reading, limit: nil, toppingUp: false)
            == "Running on the battery. About 1 h 27 min left at this rate.")
    }

    @Test func batteryPowerFallsBackToVoltageTimesCurrent() throws {
        var raw = try fixture("discharging")
        raw["PowerTelemetryData"] = nil
        let reading = try #require(BatteryParser.parse(raw))
        #expect(reading.batteryTelemetryMW == nil)
        #expect(abs(reading.batteryPowerW + 47.07) < 0.01)   // 12.693 V times -3.708 A
    }

    @Test func aCurrentStoredAsWrappedUnsignedReadsAsNegative() throws {
        var raw = try fixture("discharging")
        raw["Amperage"] = NSNumber(value: UInt64.max - 1819)
        #expect(BatteryParser.parse(raw)?.amperageMA == -1820)
    }

    @Test func fullCaptureFromThisMac() throws {
        let raw = try fixture("full")
        let reading = try #require(BatteryParser.parse(raw))
        #expect(reading.percent == 100)
        #expect(reading.state == .full)
        #expect(reading.fullyCharged)
        #expect(!reading.isCharging)
        // A full battery on the adapter trickles a little: macOS stores that as a wrapped negative current.
        #expect(reading.amperageMA <= 0 && reading.amperageMA > -400)
        #expect(reading.timeRemainingMinutes == nil)
        #expect(reading.adapterWatts == 90)
        #expect(PowerFlow(reading).mode == .holding)
        #expect(BatteryText.statusSentence(reading, limit: nil, toppingUp: false)
            == "Fully charged. Your Mac is running on the adapter and the battery is resting.")
    }

    @Test func trickleChargeAtOneHundredPercentCountsAsFull() throws {
        var raw = try fixture("charging")
        raw["CurrentCapacity"] = 100
        let reading = try #require(BatteryParser.parse(raw))
        #expect(reading.isCharging)
        #expect(reading.state == .full)
        #expect(BatteryText.detailLine(reading, limit: nil) == "Running on the adapter")
        #expect(BatteryText.symbolName(reading) == "battery.100percent")
    }

    @Test func pluggedInBelowFullAndNotChargingIsItsOwnState() throws {
        var raw = try fixture("charging")
        raw["IsCharging"] = false
        raw["Amperage"] = 0
        let reading = try #require(BatteryParser.parse(raw))
        #expect(reading.state == .pluggedNotCharging)
    }

    @Test func unknownTimeRemainingIsNil() throws {
        var raw = try fixture("charging")
        raw["TimeRemaining"] = 65535
        #expect(BatteryParser.parse(raw)?.timeRemainingMinutes == nil)
    }

    @Test func olderMacsPublishTemperatureInTheRegistry() throws {
        var raw = try fixture("charging")
        raw["Temperature"] = 3012
        #expect(BatteryParser.parse(raw)?.temperatureC == 30.12)
    }

    @Test func topLevelCapacityFieldsAreUsedWhenBatteryDataIsMissing() throws {
        var raw = try fixture("charging")
        raw["BatteryData"] = nil
        raw["DesignCapacity"] = 6000
        raw["AppleRawMaxCapacity"] = 5400
        raw["AppleRawCurrentCapacity"] = 2700
        let reading = try #require(BatteryParser.parse(raw))
        #expect(reading.measuredCapacityPercent == 90)
        #expect(reading.currentCapacityMAh == 2700)
    }

    @Test func missingChargeLevelGivesNoReading() {
        #expect(BatteryParser.parse(["CycleCount": 3]) == nil)
    }

    @Test func healthNeverExceedsOneHundred() {
        let reading = BatteryReading(
            timestamp: Date(), percent: 50, isCharging: false, externalConnected: false, fullyCharged: false,
            cycleCount: 1, designCapacityMAh: 6000, maxCapacityMAh: 6100, currentCapacityMAh: 3000,
            voltageMV: 12000, amperageMA: -1000
        )
        #expect(reading.measuredCapacityPercent == 100)
    }
}

@Suite struct SMCDecodeTests {
    @Test func littleEndianFloat() {
        let value = SMCReader.Value(type: "flt ", bytes: [0x00, 0x00, 0x12, 0x42])
        #expect(SMCReader.decodeTemperature(value) == 36.5)
    }

    @Test func fixedPointSP78() {
        let value = SMCReader.Value(type: "sp78", bytes: [0x1E, 0x80])
        #expect(SMCReader.decodeTemperature(value) == 30.5)
    }

    @Test func unknownTypeIsIgnored() {
        #expect(SMCReader.decodeTemperature(.init(type: "ui8 ", bytes: [36])) == nil)
    }

    @Test func keyCodeIsBigEndianFourCC() {
        #expect(SMCReader.fourCC("TB0T") == 0x5442_3054)
    }
}

@Suite struct TextTests {
    private func reading(percent: Int, charging: Bool, plugged: Bool, minutes: Int? = nil, full: Bool = false) -> BatteryReading {
        BatteryReading(
            timestamp: Date(), percent: percent, isCharging: charging, externalConnected: plugged, fullyCharged: full,
            cycleCount: 10, designCapacityMAh: 6000, maxCapacityMAh: 5800, currentCapacityMAh: 3000,
            voltageMV: 12000, amperageMA: charging ? 1000 : -1000, timeRemainingMinutes: minutes
        )
    }

    @Test func menuBarTitle() {
        #expect(BatteryText.menuBarTitle(reading(percent: 98, charging: true, plugged: true)) == "98%")
        #expect(BatteryText.menuBarTitle(nil) == "--%")
    }

    @Test func symbolFollowsLevelAndCharging() {
        #expect(BatteryText.symbolName(reading(percent: 40, charging: true, plugged: true)) == "battery.100percent.bolt")
        #expect(BatteryText.symbolName(reading(percent: 95, charging: false, plugged: false)) == "battery.100percent")
        #expect(BatteryText.symbolName(reading(percent: 70, charging: false, plugged: false)) == "battery.75percent")
        #expect(BatteryText.symbolName(reading(percent: 50, charging: false, plugged: false)) == "battery.50percent")
        #expect(BatteryText.symbolName(reading(percent: 20, charging: false, plugged: false)) == "battery.25percent")
        #expect(BatteryText.symbolName(reading(percent: 5, charging: false, plugged: false)) == "battery.0percent")
    }

    @Test func durations() {
        #expect(BatteryText.duration(minutes: 18) == "18 min")
        #expect(BatteryText.duration(minutes: 120) == "2 h")
        #expect(BatteryText.duration(minutes: 201) == "3 h 21 min")
    }

    @Test func detailLines() {
        let limited = ChargeLimitState(supported: true, limit: 80, options: [80, 85, 90, 95, 100])
        let off = ChargeLimitState(supported: true, limit: 100, options: [80, 85, 90, 95, 100])
        #expect(BatteryText.detailLine(reading(percent: 60, charging: true, plugged: true, minutes: 18), limit: off) == "18 min to full")
        #expect(BatteryText.detailLine(reading(percent: 60, charging: true, plugged: true, minutes: 18), limit: limited) == "18 min to 80%")
        #expect(BatteryText.detailLine(reading(percent: 60, charging: false, plugged: false, minutes: 201), limit: off) == "3 h 21 min left")
        #expect(BatteryText.detailLine(reading(percent: 80, charging: false, plugged: true), limit: limited) == "Holding at the 80% limit")
        #expect(BatteryText.detailLine(reading(percent: 97, charging: false, plugged: true), limit: off) == "Running on the adapter")
    }

    @Test func watts() {
        #expect(BatteryText.watts(17.24, signed: true) == "+17.2 W")
        #expect(BatteryText.watts(-22.71, signed: true) == "-22.7 W")
        #expect(BatteryText.watts(0) == "0 W")
        #expect(BatteryText.milliampHours(5923) == "5,923")
    }
}
