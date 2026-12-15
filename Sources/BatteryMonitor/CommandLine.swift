import AppKit
import BatteryKit
import SwiftUI

/// Command-line modes. They let a script, or a Shortcuts "Run Shell Script" step, read and drive the app.
enum CLI {
    static let usage = """
    BatteryMonitor                       start the menu bar app
    BatteryMonitor --open-dashboard      start the app with its window open
    BatteryMonitor --keep-awake <min>    start the app and keep the Mac awake for that many minutes
    BatteryMonitor --dump                print the current reading, power flow and charge limit as JSON
    BatteryMonitor --limit               print the charge limit
    BatteryMonitor --limit <n|off>       set the charge limit to a value macOS offers, or turn it off
    BatteryMonitor --topup <start|stop|status>
                                         charge to 100% once, or go back to the earlier limit
    BatteryMonitor --setting <name> <value>
                                         change a setting, for example: --setting menu-bar-power on
    BatteryMonitor --energy              print the apps using the most power over two seconds
    BatteryMonitor --snapshot <png> [--dashboard] [--dark]
                                         draw the panel or the dashboard to a PNG file
    BatteryMonitor --icon <png> <percent> [--charging] [--light]
                                         draw the menu bar icon to a PNG file
    BatteryMonitor --flow-frames <dir> [--fixtures <dir>]
                                         draw still frames of the power flow in each of its four states,
                                         from saved battery captures when a fixtures folder is given
    """

    @MainActor
    static func run(_ arguments: [String]) -> Int32? {
        guard let command = arguments.first else { return nil }
        switch command {
        case "--dump":
            return dump()
        case "--limit":
            return limit(arguments.dropFirst().first)
        case "--topup":
            return topUp(arguments.dropFirst().first)
        case "--setting":
            return setting(arguments.dropFirst().first, arguments.dropFirst(2).first)
        case "--energy":
            return energy()
        case "--icon":
            guard arguments.count >= 3, let percent = Int(arguments[2]) else { return fail("Usage: BatteryMonitor --icon <png> <percent> [--charging] [--light]") }
            guard let bitmap = MenuBarIcon.preview(percent: percent, charging: arguments.contains("--charging"), dark: !arguments.contains("--light")),
                  let png = bitmap.representation(using: .png, properties: [:]) else { return fail("Could not draw the icon") }
            do {
                try png.write(to: URL(fileURLWithPath: arguments[1]))
            } catch {
                return fail("Could not write \(arguments[1]): \(error.localizedDescription)")
            }
            print("\(bitmap.pixelsWide) x \(bitmap.pixelsHigh)")
            return 0
        case "--snapshot":
            guard arguments.count >= 2 else { print(usage); return 64 }
            return snapshot(to: arguments[1], dashboard: arguments.contains("--dashboard"), dark: arguments.contains("--dark"))
        case "--flow-frames":
            guard arguments.count >= 2 else { print(usage); return 64 }
            let fixtures = arguments.firstIndex(of: "--fixtures").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            return flowFrames(into: arguments[1], fixtures: fixtures)
        case "--help", "-h":
            print(usage)
            return 0
        default:
            return nil
        }
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
        return 1
    }

    @MainActor
    private static func dump() -> Int32 {
        let model = BatteryModel()
        model.loadOnce(includeHealth: true)
        guard let reading = model.reading else { return fail("No battery found") }
        let flow = PowerFlow(reading)
        let temperatures = model.temperatureSources
        func rounded(_ value: Double, _ places: Double = 100) -> Double { (value * places).rounded() / places }
        var output: [String: Any] = [
            "percent": reading.percent,
            "state": reading.state.rawValue,
            "isCharging": reading.isCharging,
            "externalConnected": reading.externalConnected,
            "fullyCharged": reading.fullyCharged,
            "cycleCount": reading.cycleCount,
            "designCapacityMAh": reading.designCapacityMAh,
            "maxCapacityMAh": reading.maxCapacityMAh,
            "currentCapacityMAh": reading.currentCapacityMAh,
            "measuredCapacityPercent": reading.measuredCapacityPercent,
            "voltageMV": reading.voltageMV,
            "amperageMA": reading.amperageMA,
            "menuBarTitle": BatteryText.menuBarTitle(
                reading, showPercent: model.settings.menuBarShowsPercent, showPower: model.settings.menuBarShowsPower,
                showTemperature: model.settings.menuBarShowsTemperature
            ),
            "statusSentence": BatteryText.statusSentence(reading, limit: model.limit, toppingUp: model.toppingUp),
            "historySamples": model.samples.count,
            "flow": [
                "mode": flow.mode.rawValue,
                "adapterW": rounded(flow.adapterW),
                "batteryW": rounded(flow.batteryW),
                "macW": rounded(flow.macW),
                "readAt": reading.timestamp.timeIntervalSince1970,
                "streams": flow.streams.map { ["from": $0.from.rawValue, "to": $0.to.rawValue, "watts": rounded($0.watts)] },
            ],
            "topUp": ["active": model.state.topUp.active, "previousLimit": model.state.topUp.previousLimit],
        ]
        output["healthPercent"] = model.macOSHealth
        output["hardwarePercent"] = reading.hardwarePercent
        output["designCycleCount"] = reading.designCycleCount
        output["timeRemainingMinutes"] = reading.timeRemainingMinutes
        output["adapterWatts"] = reading.adapterWatts
        output["systemPowerInMW"] = reading.systemPowerInMW
        output["systemLoadMW"] = reading.systemLoadMW
        output["temperatureC"] = reading.temperatureC.map { rounded($0) }
        output["packTemperatureC"] = temperatures.pack.map { rounded($0) }
        output["smcTemperatureC"] = temperatures.smc.map { rounded($0) }
        if let limit = model.limit {
            output["limit"] = ["supported": limit.supported, "limit": limit.limit, "options": limit.options]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]) else { return 1 }
        print(String(decoding: data, as: UTF8.self))
        return 0
    }

    private static func describe(_ state: ChargeLimitState) {
        print("limit: \(state.limit >= 100 ? "off" : "\(state.limit)%")")
        print("options: \(state.options.map(String.init).joined(separator: " "))")
    }

    private static var actions: ChargeActions {
        ChargeActions(
            controller: ChargeLimitController(backend: PowerUIChargeLimitBackend()),
            stateFile: JSONFile<AppState>(url: AppPaths.state)
        )
    }

    private static func limit(_ value: String?) -> Int32 {
        do {
            if let value {
                guard let percent = value.lowercased() == "off" ? 100 : Int(value) else { print(usage); return 64 }
                try actions.setLimit(percent)
            }
            describe(try actions.state())
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func topUp(_ verb: String?) -> Int32 {
        do {
            switch verb {
            case "start": try actions.startTopUp(plugged: LiveBatterySource().read()?.externalConnected ?? false)
            case "stop": try actions.stopTopUp()
            case "status", nil: break
            default:
                print(usage)
                return 64
            }
            let topUp = actions.topUp
            print("top up: \(topUp.active ? "on, returns to \(topUp.previousLimit)%" : "off")")
            describe(try actions.state())
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
    }

    static let settingNames = [
        "menu-bar-percent", "menu-bar-power", "menu-bar-temperature", "charge-alert", "charge-alert-at",
        "heat-alert", "heat-alert-at", "keep-awake-floor", "keep-awake-ends-unplugged",
    ]

    /// Changes one setting through the same binding the window's controls use, so it is saved the same way.
    @MainActor
    private static func setting(_ name: String?, _ value: String?) -> Int32 {
        guard let name, let value else { print("settings: \(settingNames.joined(separator: ", "))"); return 64 }
        let model = BatteryModel()
        let flag: Bool? = ["on", "true", "yes"].contains(value.lowercased()) ? true : ["off", "false", "no"].contains(value.lowercased()) ? false : nil
        let number = Int(value)
        switch (name, flag, number) {
        case let ("menu-bar-percent", on?, _): model.binding(\.menuBarShowsPercent).wrappedValue = on
        case let ("menu-bar-power", on?, _): model.binding(\.menuBarShowsPower).wrappedValue = on
        case let ("menu-bar-temperature", on?, _): model.binding(\.menuBarShowsTemperature).wrappedValue = on
        case let ("charge-alert", on?, _): model.binding(\.alerts.chargeAlertEnabled).wrappedValue = on
        case let ("charge-alert-at", _, n?) where (50...100).contains(n): model.binding(\.alerts.chargeThreshold).wrappedValue = n
        case let ("heat-alert", on?, _): model.binding(\.alerts.temperatureAlertEnabled).wrappedValue = on
        case let ("heat-alert-at", _, n?) where (30...50).contains(n): model.binding(\.alerts.temperatureThresholdC).wrappedValue = Double(n)
        case let ("keep-awake-floor", _, n?) where (5...95).contains(n): model.binding(\.keepAwake.stopBelowPercent).wrappedValue = n
        case let ("keep-awake-ends-unplugged", on?, _): model.binding(\.keepAwake.stopWhenUnplugged).wrappedValue = on
        default:
            return fail("Unknown setting or value. Settings: \(settingNames.joined(separator: ", ")). Switches take on or off.")
        }
        print("\(name) = \(value)")
        return 0
    }

    private static func energy() -> Int32 {
        let sampler = EnergySampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 2)
        let apps = sampler.sample(minimumWatts: 0.05, limit: 8)
        let list = apps.map { ["name": $0.name, "watts": ($0.watts * 100).rounded() / 100, "processes": $0.pids.count] as [String: Any] }
        guard let data = try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys]) else { return 1 }
        print(String(decoding: data, as: UTF8.self))
        return 0
    }

    // MARK: Drawing to files

    /// Draws a view into a PNG. The window sits off screen and is never shown.
    @MainActor
    private static func render(_ view: some View, dark: Bool, settle: TimeInterval = 1.0) -> Data? {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.appearance = app.appearance
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        // Always two pixels to a point, whatever screen the Mac is using, so pictures can be compared.
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.orderOut(nil)
        return bitmap.representation(using: .png, properties: [:])
    }

    @MainActor
    private static func snapshot(to path: String, dashboard: Bool, dark: Bool) -> Int32 {
        let model = BatteryModel()
        model.loadOnce(includeHealth: dashboard)
        let png: Data?
        if dashboard {
            png = render(DashboardView(model: model).frame(width: 820, height: 1180), dark: dark)
        } else {
            png = render(PanelView(model: model, openDashboard: {}).frame(width: PanelView.width), dark: dark)
        }
        guard let png else { return fail("Could not draw the view.") }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            return fail(error.localizedDescription)
        }
        print("wrote \(path)")
        return 0
    }

    /// Still frames of the flow for each state, at two moments of the animation, plus one with motion off.
    @MainActor
    private static func flowFrames(into directory: String, fixtures: String?) -> Int32 {
        /// The flow a saved battery capture gives, or a made-up one when there is no capture to use.
        func flow(_ fixture: String, madeUp: PowerFlow) -> PowerFlow {
            guard let fixtures,
                  let data = FileManager.default.contents(atPath: "\(fixtures)/\(fixture).plist"),
                  let raw = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let reading = BatteryParser.parse(raw)
            else { return madeUp }
            return PowerFlow(reading)
        }
        // No capture exists of a charger that cannot keep up, so that state always uses made-up numbers.
        let states: [(name: String, flow: PowerFlow)] = [
            ("charging", flow("charging", madeUp: PowerFlow(adapterW: 80.4, batteryW: 20.3, plugged: true))),
            ("holding", flow("full", madeUp: PowerFlow(adapterW: 62.0, batteryW: 0.2, plugged: true))),
            ("battery", flow("discharging", madeUp: PowerFlow(adapterW: 0, batteryW: -22.7, plugged: false))),
            ("weak", PowerFlow(adapterW: 29.6, batteryW: -8.2, plugged: true)),
        ]
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            for state in states {
                let frames: [(suffix: String, phase: Double, motion: Bool)] = [("a", 0.10, true), ("b", 0.45, true), ("still", 0.45, false)]
                for frame in frames {
                    let view = FlowCanvas(values: FlowValues(state.flow), phases: [frame.phase, frame.phase, frame.phase], showsMotion: frame.motion)
                        .frame(width: 312, height: 150)
                        .padding(14)
                    guard let png = render(view, dark: true, settle: 0.25) else { return fail("Could not draw \(state.name).") }
                    try png.write(to: URL(fileURLWithPath: "\(directory)/\(state.name)-\(frame.suffix).png"))
                }
                let streams = state.flow.streams.map { "\($0.from.rawValue)>\($0.to.rawValue)=\(String(format: "%.3f", $0.watts))" }
                print("\(state.name): \(state.flow.mode.rawValue) \(streams.joined(separator: " "))")
            }
        } catch {
            return fail(error.localizedDescription)
        }
        return 0
    }
}
