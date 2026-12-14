import Foundation
import Testing
@testable import BatteryKit

@Suite struct PowerFlowTests {
    @Test func chargingSplitsTheAdapterBetweenBatteryAndMac() throws {
        let flow = PowerFlow(try #require(BatteryParser.parse(try fixture("charging"))))
        #expect(flow.mode == .charging)
        #expect(abs(flow.adapterW - 80.364) < 0.001)
        #expect(flow.batteryW == 17.243)
        // What is left for the Mac is exactly the system load macOS reports in the same reading.
        #expect(abs(flow.macW - 63.121) < 0.0001)
        #expect(flow.streams.map(\.from) == [.adapter, .adapter])
        #expect(flow.streams.map(\.to) == [.battery, .mac])
        // Everything that comes in goes somewhere.
        #expect(abs(flow.streams.reduce(0) { $0 + $1.watts } - flow.adapterW) < 0.001)
    }

    @Test func holdingSendsEverythingToTheMac() {
        // 0.4 W trickles into the battery, too little to draw. The Mac gets the rest.
        let flow = PowerFlow(adapterW: 42, batteryW: 0.4, plugged: true)
        #expect(flow.mode == .holding)
        #expect(abs(flow.macW - 41.6) < 0.0001)
        #expect(flow.streams == [.init(from: .adapter, to: .mac, watts: flow.macW)])
        // A trickle out of the battery adds to what the Mac uses.
        #expect(abs(PowerFlow(adapterW: 60, batteryW: -0.826, plugged: true).macW - 60.826) < 0.0001)
    }

    @Test func aTrickleEitherWayStillCountsAsHolding() {
        #expect(PowerFlow(adapterW: 60, batteryW: -1.2, plugged: true).mode == .holding)
        #expect(PowerFlow(adapterW: 60, batteryW: 1.4, plugged: true).mode == .holding)
        #expect(PowerFlow(adapterW: 60, batteryW: 1.5, plugged: true).mode == .charging)
        #expect(PowerFlow(adapterW: 60, batteryW: -1.5, plugged: true).mode == .chargerTooWeak)
    }

    @Test func onBatteryTheBatteryIsTheOnlySource() throws {
        let flow = PowerFlow(try #require(BatteryParser.parse(try fixture("discharging"))))
        #expect(flow.mode == .onBattery)
        #expect(flow.adapterW == 0)
        #expect(abs(flow.macW - 39.765) < 0.0001)   // the system load in the same capture
        #expect(flow.streams.count == 1)
        #expect(flow.watts(from: .battery, to: .mac) == flow.macW)
        #expect(flow.watts(from: .adapter, to: .mac) == 0)
    }

    @Test func aWeakChargerIsToppedUpByTheBattery() {
        let flow = PowerFlow(adapterW: 29.6, batteryW: -8.18, plugged: true)
        #expect(flow.mode == .chargerTooWeak)
        #expect(abs(flow.macW - 37.78) < 0.001)
        #expect(flow.watts(from: .adapter, to: .mac) == 29.6)
        #expect(flow.watts(from: .battery, to: .mac) == 8.18)
    }

    @Test func pluggedInButRunningFromTheBatteryCountsTheAdaptersTrickle() {
        // What macOS does above the limit: the adapter gives 0.4 W and the battery the rest.
        let flow = PowerFlow(adapterW: 0.4, batteryW: -26, plugged: true)
        #expect(flow.mode == .onBattery)
        #expect(abs(flow.macW - 26.4) < 0.0001)
        #expect(flow.streams == [.init(from: .battery, to: .mac, watts: flow.macW)])
    }

    @Test func adapterPowerIsIgnoredWhenUnplugged() {
        let flow = PowerFlow(adapterW: 30, batteryW: -12, plugged: false)
        #expect(flow.mode == .onBattery)
        #expect(flow.adapterW == 0)
        #expect(flow.macW == 12)
    }

    @Test func olderMacsWithoutAdapterTelemetryStillBalance() throws {
        var raw = try fixture("charging")
        raw["PowerTelemetryData"] = ["SystemLoad": 30000]
        let flow = PowerFlow(try #require(BatteryParser.parse(raw)))
        #expect(flow.mode == .charging)
        #expect(abs(flow.adapterW - 50.27) < 0.01)
        #expect(abs(flow.macW - 30) < 0.01)
    }

    @Test func streamThicknessIsProportionalToWatts() {
        let t = PowerFlow.streamThickness(watts: [8.2, 29.6, 0], available: 128)
        #expect(abs(t[0] - 8.2 / 90 * 128) < 0.0001)
        #expect(abs(t[1] - 29.6 / 90 * 128) < 0.0001)
        #expect(t[2] == 0)
        // Twice the watts draws twice as thick, for small streams as well as large ones.
        #expect(abs(t[1] / t[0] - 29.6 / 8.2) < 0.0001)
        let small = PowerFlow.streamThickness(watts: [3, 6, 12], available: 128)
        #expect(abs(small[1] / small[0] - 2) < 0.0001 && abs(small[2] / small[1] - 2) < 0.0001)
    }

    @Test func streamThicknessFillsTheHeightAboveFullScale() {
        let t = PowerFlow.streamThickness(watts: [40, 100, 0], available: 128)
        #expect(abs(t[0] + t[1] - 128) < 0.0001)
        #expect(abs(t[1] / t[0] - 2.5) < 0.0001)
    }

    @Test func aTrickleStaysVisibleAndFadesInOverItsFirstWatt() {
        #expect(PowerFlow.streamThickness(watts: [1.2], available: 128)[0] == 3)
        #expect(PowerFlow.streamThickness(watts: [0.5], available: 128)[0] == 1.5)
        #expect(PowerFlow.streamThickness(watts: [0], available: 128)[0] == 0)
    }

    @Test func hardwarePercentUsesTheBatterysOwnCount() throws {
        let reading = try #require(BatteryParser.parse(try fixture("charging")))
        #expect(reading.hardwarePercent == 96)   // 5687 of 5923 mAh, while macOS shows 97%
    }
}

@Suite struct StatusSentenceTests {
    private func reading(percent: Int, charging: Bool, plugged: Bool, amps: Int, minutes: Int? = nil, powerIn: Int? = 40000) -> BatteryReading {
        BatteryReading(
            timestamp: Date(), percent: percent, isCharging: charging, externalConnected: plugged, fullyCharged: false,
            cycleCount: 10, designCapacityMAh: 6000, maxCapacityMAh: 5800, currentCapacityMAh: 3000,
            voltageMV: 12000, amperageMA: amps, timeRemainingMinutes: minutes, systemPowerInMW: plugged ? powerIn : 0
        )
    }

    private let limit80 = ChargeLimitState(supported: true, limit: 80, options: [80, 85, 90, 95, 100])

    @Test func sentences() {
        #expect(BatteryText.statusSentence(reading(percent: 60, charging: true, plugged: true, amps: 1500, minutes: 18), limit: limit80, toppingUp: false)
            == "Charging to your 80% limit. About 18 min to go.")
        #expect(BatteryText.statusSentence(reading(percent: 60, charging: true, plugged: true, amps: 1500, minutes: 18), limit: nil, toppingUp: false)
            == "Charging to 100%. About 18 min to go.")
        #expect(BatteryText.statusSentence(reading(percent: 90, charging: true, plugged: true, amps: 1500, minutes: 30), limit: nil, toppingUp: true)
            == "Topping up to 100%. About 30 min to go. The limit returns when you unplug.")
        #expect(BatteryText.statusSentence(reading(percent: 80, charging: false, plugged: true, amps: 0), limit: limit80, toppingUp: false)
            == "Holding at your 80% limit. Your Mac is running on the adapter and the battery is resting.")
        #expect(BatteryText.statusSentence(reading(percent: 55, charging: false, plugged: false, amps: -1500, minutes: 201), limit: limit80, toppingUp: false)
            == "Running on the battery. About 3 h 21 min left at this rate.")
        #expect(BatteryText.statusSentence(reading(percent: 55, charging: false, plugged: true, amps: -700, powerIn: 29600), limit: limit80, toppingUp: false)
            == "The charger cannot keep up, so the battery is covering 8.4 W. The charge will drop while this lasts.")
    }

    @Test func aboveTheLimitMacOSDrainsTheBatteryAndTheSentenceSaysSo() {
        let draining = reading(percent: 88, charging: false, plugged: true, amps: -2200, powerIn: 400)
        #expect(PowerFlow(draining).mode == .onBattery)
        #expect(BatteryText.statusSentence(draining, limit: limit80, toppingUp: false)
            == "The charge is above your 80% limit, so macOS is running your Mac from the battery until it comes down to 80%.")
        // Shortcuts must not call this state "Holding": the battery is running the Mac.
        #expect(BatteryText.stateName(draining, toppingUp: false) == "On battery while plugged in")
        // The same flow with no limit set is something else: a charger that is giving nothing.
        #expect(BatteryText.statusSentence(draining, limit: nil, toppingUp: false)
            == "Plugged in, but the adapter is supplying almost nothing, so the battery is running your Mac.")
        // At the limit with the battery resting, the old sentence still applies.
        #expect(BatteryText.statusSentence(reading(percent: 80, charging: false, plugged: true, amps: 0), limit: limit80, toppingUp: false)
            == "Holding at your 80% limit. Your Mac is running on the adapter and the battery is resting.")
    }

    @Test func stateNamesForShortcuts() {
        #expect(BatteryText.stateName(reading(percent: 60, charging: true, plugged: true, amps: 1500), toppingUp: false) == "Charging")
        #expect(BatteryText.stateName(reading(percent: 90, charging: true, plugged: true, amps: 1500), toppingUp: true) == "Topping up")
        #expect(BatteryText.stateName(reading(percent: 80, charging: false, plugged: true, amps: 0), toppingUp: false) == "Holding")
        #expect(BatteryText.stateName(reading(percent: 100, charging: false, plugged: true, amps: 0), toppingUp: false) == "Full")
        #expect(BatteryText.stateName(reading(percent: 55, charging: false, plugged: false, amps: -1500), toppingUp: false) == "On battery")
        #expect(BatteryText.stateName(reading(percent: 55, charging: false, plugged: true, amps: -700, powerIn: 29600), toppingUp: false) == "Charger too weak")
        #expect(BatteryText.stateName(reading(percent: 88, charging: false, plugged: true, amps: -2200, powerIn: 400), toppingUp: false) == "On battery while plugged in")
    }

    @Test func aTopUpWaitingForPowerIsMentionedOnBattery() {
        #expect(BatteryText.statusSentence(reading(percent: 55, charging: false, plugged: false, amps: -1500, minutes: 201), limit: nil, toppingUp: true)
            == "Running on the battery. About 3 h 21 min left at this rate. The top up starts when you plug in.")
    }

    @Test func menuBarTitleFollowsSettings() {
        let r = BatteryReading(
            timestamp: Date(), percent: 80, isCharging: true, externalConnected: true, fullyCharged: false,
            cycleCount: 1, designCapacityMAh: 6000, maxCapacityMAh: 5800, currentCapacityMAh: 3000,
            voltageMV: 12000, amperageMA: 1500, temperatureC: 34.6
        )
        #expect(BatteryText.menuBarTitle(r, showPercent: true, showPower: false, showTemperature: false) == "80%")
        #expect(BatteryText.menuBarTitle(r, showPercent: true, showPower: true, showTemperature: true) == "80%  +18.0 W  35°")
        #expect(BatteryText.menuBarTitle(r, showPercent: false, showPower: false, showTemperature: false) == "")
        #expect(BatteryText.menuBarTitle(nil, showPercent: true, showPower: true, showTemperature: true) == "--%")
    }
}

@Suite struct TopUpTests {
    @Test func startLiftsTheLimitAndRemembersIt() {
        let (state, action) = TopUpPolicy.start(TopUpState(), currentLimit: 80, plugged: true)
        #expect(state == TopUpState(active: true, previousLimit: 80, pluggedSinceStart: true))
        #expect(action == .setLimit(100))
    }

    @Test func unpluggingStraightAfterStartingOnPowerEndsIt() {
        // No reading arrives between pressing Top Up and pulling the plug: the next one must still end it.
        let started = TopUpPolicy.start(TopUpState(), currentLimit: 80, plugged: true).0
        let unplugged = TopUpPolicy.onReading(started, plugged: false, currentLimit: 100)
        #expect(unplugged.0.active == false)
        #expect(unplugged.1 == .setLimit(80))
    }

    @Test func startDoesNothingWithoutALimitOrWhenAlreadyRunning() {
        #expect(TopUpPolicy.start(TopUpState(), currentLimit: 100, plugged: true).1 == .none)
        #expect(!TopUpPolicy.start(TopUpState(), currentLimit: 100, plugged: true).0.active)
        let running = TopUpState(active: true, previousLimit: 85)
        #expect(TopUpPolicy.start(running, currentLimit: 100, plugged: true) == (running, .none) as (TopUpState, TopUpAction))
    }

    @Test func unpluggingPutsTheOldLimitBack() {
        let running = TopUpState(active: true, previousLimit: 85)
        let onPower = TopUpPolicy.onReading(running, plugged: true, currentLimit: 100)
        #expect(onPower.0 == TopUpState(active: true, previousLimit: 85, pluggedSinceStart: true))
        #expect(onPower.1 == .none)
        let unplugged = TopUpPolicy.onReading(onPower.0, plugged: false, currentLimit: 100)
        #expect(unplugged.0 == TopUpState(active: false, previousLimit: 85))
        #expect(unplugged.1 == .setLimit(85))
    }

    @Test func aTopUpStartedUnpluggedWaitsForTheNextCharge() {
        // Started on battery, say by a schedule the night before a trip: it must not end straight away.
        let started = TopUpPolicy.start(TopUpState(), currentLimit: 80, plugged: false).0
        #expect(started.pluggedSinceStart == false)
        let stillUnplugged = TopUpPolicy.onReading(started, plugged: false, currentLimit: 100)
        #expect(stillUnplugged.0 == started && stillUnplugged.1 == .none)
        let charging = TopUpPolicy.onReading(stillUnplugged.0, plugged: true, currentLimit: 100)
        #expect(charging.0.active && charging.0.pluggedSinceStart)
        let leaving = TopUpPolicy.onReading(charging.0, plugged: false, currentLimit: 100)
        #expect(leaving.0.active == false && leaving.1 == .setLimit(80))
    }

    @Test func aSavedTopUpFromBeforeThisFieldStillLoads() throws {
        let old = Data(#"{"topUp": {"active": true, "previousLimit": 85}, "tasks": [], "runs": []}"#.utf8)
        let state = try JSONDecoder().decode(AppState.self, from: old)
        #expect(state.topUp == TopUpState(active: true, previousLimit: 85, pluggedSinceStart: false))
    }

    @Test func stoppingByHandPutsTheOldLimitBack() {
        let stopped = TopUpPolicy.stop(TopUpState(active: true, previousLimit: 90))
        #expect(stopped.0.active == false && stopped.1 == .setLimit(90))
        #expect(TopUpPolicy.stop(TopUpState()).1 == .none)
    }

    @Test func aLimitSetByHandDuringTopUpWins() {
        let result = TopUpPolicy.onReading(TopUpState(active: true, previousLimit: 80), plugged: true, currentLimit: 90)
        #expect(result.0.active == false)
        #expect(result.1 == .none)
    }

    @Test func nothingHappensWhenIdle() {
        #expect(TopUpPolicy.onReading(TopUpState(), plugged: false, currentLimit: 80).1 == .none)
    }
}

@Suite struct ChargeActionsTests {
    private func actions(limit: Int) -> (ChargeActions, FakeLimitBackend, JSONFile<AppState>) {
        let backend = FakeLimitBackend()
        backend.limit = limit
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("battery-monitor-tests-\(UUID().uuidString)/state.json")
        let file = JSONFile<AppState>(url: url)
        return (ChargeActions(controller: ChargeLimitController(backend: backend), stateFile: file), backend, file)
    }

    @Test func topUpLiftsTheLimitAndSavesWhatToRestore() throws {
        let (actions, backend, file) = actions(limit: 85)
        #expect(try actions.startTopUp(plugged: true) == TopUpState(active: true, previousLimit: 85, pluggedSinceStart: true))
        #expect(backend.limit == 100)
        #expect(file.load(fallback: AppState()).topUp == TopUpState(active: true, previousLimit: 85, pluggedSinceStart: true))
        #expect(try actions.stopTopUp() == TopUpState(active: false, previousLimit: 85))
        #expect(backend.limit == 85)
        #expect(file.load(fallback: AppState()).topUp.active == false)
    }

    @Test func topUpNeedsALimitToLift() {
        let (actions, backend, _) = actions(limit: 100)
        #expect(throws: ChargeActions.Failure.noLimitToLift) { try actions.startTopUp(plugged: true) }
        #expect(backend.calls.isEmpty)
    }

    @Test func aLimitSetByHandEndsTheTopUp() throws {
        let (actions, backend, file) = actions(limit: 80)
        try actions.startTopUp(plugged: false)
        #expect(try actions.setLimit(90).limit == 90)
        #expect(backend.limit == 90)
        #expect(file.load(fallback: AppState()).topUp.active == false)
        // Stopping now changes nothing: there is no top up to end.
        try actions.stopTopUp()
        #expect(backend.limit == 90)
    }

    @Test func settingTheLimitKeepsSavedTasks() throws {
        let (actions, _, file) = actions(limit: 80)
        let task = ScheduledTask(action: .topUp, repeats: .daily, hour: 7, minute: 0, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        try file.save(AppState(topUp: TopUpState(active: true, previousLimit: 80), tasks: [task]))
        try actions.setLimit(85)
        #expect(file.load(fallback: AppState()).tasks == [task])
    }

    @Test func unsupportedMacsAreRefused() {
        let (actions, backend, _) = actions(limit: 80)
        backend.supported = false
        #expect(throws: ChargeLimitError.unsupported) { try actions.setLimit(80) }
        #expect(throws: ChargeLimitError.unsupported) { try actions.startTopUp(plugged: true) }
    }
}

@Suite struct KeepAwakeTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func endsWhenTheTimeIsUp() {
        let session = KeepAwakeSession(startedAt: start, endsAt: start.addingTimeInterval(1800))
        let settings = KeepAwakeSettings()
        #expect(KeepAwakePolicy.shouldEnd(session, now: start.addingTimeInterval(1799), percent: 80, plugged: true, settings: settings) == nil)
        #expect(KeepAwakePolicy.shouldEnd(session, now: start.addingTimeInterval(1800), percent: 80, plugged: true, settings: settings) == .timeUp)
    }

    @Test func anOpenEndedSessionOnlyEndsOnBatteryRules() {
        let session = KeepAwakeSession(startedAt: start, endsAt: nil)
        let later = start.addingTimeInterval(86_400)
        #expect(KeepAwakePolicy.shouldEnd(session, now: later, percent: 5, plugged: true, settings: KeepAwakeSettings()) == nil)
        #expect(KeepAwakePolicy.shouldEnd(session, now: later, percent: 21, plugged: false, settings: KeepAwakeSettings()) == nil)
        #expect(KeepAwakePolicy.shouldEnd(session, now: later, percent: 20, plugged: false, settings: KeepAwakeSettings()) == .lowBattery)
    }

    @Test func unplugRuleIsOptional() {
        let session = KeepAwakeSession(startedAt: start, endsAt: nil)
        let strict = KeepAwakeSettings(stopBelowPercent: 20, stopWhenUnplugged: true)
        #expect(KeepAwakePolicy.shouldEnd(session, now: start, percent: 90, plugged: false, settings: strict) == .unplugged)
        #expect(KeepAwakePolicy.shouldEnd(session, now: start, percent: 90, plugged: true, settings: strict) == nil)
    }

    @Test func cannotStartWhenItWouldEndAtOnce() {
        #expect(KeepAwakePolicy.canStart(percent: 15, plugged: false, settings: KeepAwakeSettings()) == false)
        #expect(KeepAwakePolicy.canStart(percent: 15, plugged: true, settings: KeepAwakeSettings()) == true)
        #expect(KeepAwakePolicy.canStart(percent: 90, plugged: false, settings: KeepAwakeSettings(stopWhenUnplugged: true)) == false)
        #expect(KeepAwakePolicy.canStart(percent: 90, plugged: false, settings: KeepAwakeSettings()) == true)
    }
}

@Suite struct ScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        return calendar
    }

    /// 2026-12-14 is a Monday.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func task(_ repeats: ScheduledTask.Repeat, hour: Int = 8, created: Date, lastRun: Date? = nil, enabled: Bool = true) -> ScheduledTask {
        ScheduledTask(action: .setLimit(80), repeats: repeats, hour: hour, minute: 30, enabled: enabled, createdAt: created, lastRun: lastRun)
    }

    @Test func notDueBeforeItsTimeAndDueAfter() {
        let t = task(.daily, created: date(14, 7))
        #expect(ScheduleEngine.due([t], now: date(14, 8, 29), calendar: calendar).isEmpty)
        #expect(ScheduleEngine.due([t], now: date(14, 8, 30), calendar: calendar) == [t])
        #expect(ScheduleEngine.due([t], now: date(14, 8, 31), calendar: calendar) == [t])
    }

    @Test func runsOncePerOccurrence() {
        let ran = task(.daily, created: date(14, 7), lastRun: date(14, 8, 30))
        #expect(ScheduleEngine.due([ran], now: date(14, 9), calendar: calendar).isEmpty)
        #expect(ScheduleEngine.due([ran], now: date(15, 8, 30), calendar: calendar) == [ran])
    }

    @Test func neverFiresForATimeBeforeItWasCreated() {
        let t = task(.daily, created: date(14, 9))
        #expect(ScheduleEngine.due([t], now: date(14, 10), calendar: calendar).isEmpty)
        #expect(ScheduleEngine.due([t], now: date(15, 8, 30), calendar: calendar) == [t])
    }

    @Test func catchesUpAfterSleepButNotForever() {
        let t = task(.daily, created: date(13, 7), lastRun: date(13, 8, 30))
        // Asleep at 08:30 on the 14th, awake at 15:00: still runs.
        #expect(ScheduleEngine.due([t], now: date(14, 15), calendar: calendar) == [t])
        // A weekly task missed by more than a day does not run late.
        let weekly = task(.weekly([2]), created: date(7, 7), lastRun: date(7, 8, 30))
        #expect(ScheduleEngine.due([weekly], now: date(14, 20), calendar: calendar) == [weekly])
        #expect(ScheduleEngine.due([weekly], now: date(15, 9), calendar: calendar).isEmpty)
    }

    @Test func weekdaysSkipTheWeekend() {
        let t = task(.weekdays, created: date(11, 7), lastRun: date(11, 8, 30))   // ran Friday the 11th
        #expect(ScheduleEngine.due([t], now: date(12, 9), calendar: calendar).isEmpty)   // Saturday
        #expect(ScheduleEngine.due([t], now: date(13, 9), calendar: calendar).isEmpty)   // Sunday
        #expect(ScheduleEngine.due([t], now: date(14, 9), calendar: calendar) == [t])    // Monday
        #expect(ScheduleEngine.nextOccurrence(of: t, after: date(12, 9), calendar: calendar) == date(14, 8, 30))
    }

    @Test func weeklyRunsOnlyOnItsDays() {
        let t = task(.weekly([2, 4]), created: date(13, 7))   // Monday and Wednesday
        #expect(ScheduleEngine.due([t], now: date(14, 9), calendar: calendar) == [t])
        let ranMonday = task(.weekly([2, 4]), created: date(13, 7), lastRun: date(14, 8, 30))
        #expect(ScheduleEngine.due([ranMonday], now: date(15, 9), calendar: calendar).isEmpty)
        #expect(ScheduleEngine.due([ranMonday], now: date(16, 9), calendar: calendar) == [ranMonday])
        #expect(ScheduleEngine.nextOccurrence(of: ranMonday, after: date(14, 9), calendar: calendar) == date(16, 8, 30))
    }

    @Test func disabledTasksNeverRun() {
        let t = task(.daily, created: date(13, 7), enabled: false)
        #expect(ScheduleEngine.due([t], now: date(14, 9), calendar: calendar).isEmpty)
    }

    @Test func summaries() {
        #expect(task(.weekdays, created: date(14, 7)).summary == "Set the charge limit to 80% · Weekdays at 08:30")
        let topUp = ScheduledTask(action: .topUp, repeats: .weekly([6, 2]), hour: 1, minute: 0, createdAt: date(14, 7))
        #expect(topUp.summary == "Top up to 100% · Mon, Fri at 01:00")
    }
}

@Suite struct EnergyTests {
    @Test func wattsComeFromCounterDeltas() {
        let watts = EnergyRanking.watts(
            previous: [1: 1_000_000_000, 2: 5_000_000_000, 3: 9_000_000_000],
            current: [1: 5_000_000_000, 2: 5_000_000_000, 3: 1_000, 4: 7_000_000_000],
            seconds: 2
        )
        #expect(watts[1] == 2.0)
        #expect(watts[2] == 0)
        #expect(watts[3] == nil)   // counter went backwards: the pid was reused
        #expect(watts[4] == nil)   // no earlier reading
        #expect(EnergyRanking.watts(previous: [1: 0], current: [1: 10], seconds: 0).isEmpty)
    }

    @Test func helpersAreCountedUnderTheirApp() {
        let chrome = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        #expect(EnergyRanking.appName(forExecutablePath: chrome) == "Google Chrome")
        #expect(EnergyRanking.appName(forExecutablePath: "/Applications/Slack.app/Contents/MacOS/Slack") == "Slack")
        #expect(EnergyRanking.appName(forExecutablePath: "/usr/libexec/mediaanalysisd") == "mediaanalysisd")
    }

    @Test func groupsRanksAndTrims() {
        let apps = EnergyRanking.group([
            (pid: 1, path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", watts: 0.4),
            (pid: 2, path: "/Applications/Google Chrome.app/Contents/Frameworks/X/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", watts: 8.6),
            (pid: 3, path: "/Applications/Slack.app/Contents/MacOS/Slack", watts: 1.2),
            (pid: 4, path: "/usr/bin/yes", watts: 3.0),
            (pid: 5, path: "/usr/libexec/quiet", watts: 0.1),
        ], minimumWatts: 0.5, limit: 2)
        #expect(apps.map(\.name) == ["Google Chrome", "yes"])
        #expect(abs(apps[0].watts - 9.0) < 0.0001)
        #expect(apps[0].pids.sorted() == [1, 2])
    }
}

@Suite struct SavedDataTests {
    private func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("battery-monitor-tests-\(UUID().uuidString)/\(name)")
    }

    @Test func settingsSurviveARestart() throws {
        let file = JSONFile<AppSettings>(url: temporaryURL("settings.json"))
        #expect(file.load(fallback: AppSettings()) == AppSettings())
        var settings = AppSettings()
        settings.menuBarShowsPower = true
        settings.alerts.chargeThreshold = 65
        settings.alerts.temperatureAlertEnabled = false
        settings.keepAwake = KeepAwakeSettings(stopBelowPercent: 35, stopWhenUnplugged: true)
        try file.save(settings)
        #expect(JSONFile<AppSettings>(url: file.url).load(fallback: AppSettings()) == settings)
    }

    @Test func aSettingsFileFromAnOlderVersionStillLoads() throws {
        let url = temporaryURL("settings.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"menuBarShowsTemperature": true}"#.utf8).write(to: url)
        let loaded = JSONFile<AppSettings>(url: url).load(fallback: AppSettings())
        #expect(loaded.menuBarShowsTemperature)
        #expect(loaded.menuBarShowsPercent)
        #expect(loaded.alerts == AlertSettings())
    }

    @Test func stateKeepsTasksAndTopUp() throws {
        let file = JSONFile<AppState>(url: temporaryURL("state.json"))
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let state = AppState(
            topUp: TopUpState(active: true, previousLimit: 85),
            tasks: [ScheduledTask(action: .topUp, repeats: .weekly([2, 6]), hour: 1, minute: 0, createdAt: created, lastRun: created)],
            runs: [ScheduleRun(taskSummary: "Top up", at: created, outcome: "Done")]
        )
        try file.save(state)
        #expect(file.load(fallback: AppState()) == state)
    }

    @Test func aBrokenFileGivesTheFallback() throws {
        let url = temporaryURL("state.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        #expect(JSONFile<AppState>(url: url).load(fallback: AppState()) == AppState())
    }

    @Test func alertDefaultsArePinned() {
        let defaults = AlertSettings()
        #expect(defaults.chargeAlertEnabled)
        #expect(defaults.chargeThreshold == 80)
        #expect(defaults.temperatureAlertEnabled)
        #expect(defaults.temperatureThresholdC == 40)
    }

    @Test func heatAlertUsesTheThresholdItIsGiven() {
        var engine = AlertEngine()
        let settings = AlertSettings(chargeAlertEnabled: false, temperatureThresholdC: 33)
        func reading(_ t: Double) -> BatteryReading {
            BatteryReading(
                timestamp: Date(), percent: 50, isCharging: true, externalConnected: true, fullyCharged: false,
                cycleCount: 1, designCapacityMAh: 6000, maxCapacityMAh: 5800, currentCapacityMAh: 3000,
                voltageMV: 12000, amperageMA: 1000, temperatureC: t
            )
        }
        #expect(engine.evaluate(reading(32.9), settings: settings).isEmpty)
        #expect(engine.evaluate(reading(33.1), settings: settings) == [.tooHot(temperatureC: 33.1, threshold: 33)])
    }

    @Test func macOSHealthFigureIsReadFromSystemProfilerOutput() {
        let json = #"{"SPPowerDataType":[{"_name":"spbattery_information","sppower_battery_health_info":{"sppower_battery_cycle_count":164,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"94%"}},{"_name":"sppower_information"}]}"#
        #expect(SystemHealth.parse(Data(json.utf8)) == 94)
        #expect(SystemHealth.parse(Data("{}".utf8)) == nil)
        #expect(SystemHealth.parse(Data("garbage".utf8)) == nil)
    }
}
