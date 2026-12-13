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
    BatteryMonitor --energy              print the apps using the most power over two seconds
    BatteryMonitor --snapshot <png> [--dashboard] [--dark]
                                         draw the panel or the dashboard to a PNG file
    BatteryMonitor --flow-frames <dir>   draw still frames of the power flow in each of its four states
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
        case "--energy":
            return energy()
        case "--snapshot":
            guard arguments.count >= 2 else { print(usage); return 64 }
            return snapshot(to: arguments[1], dashboard: arguments.contains("--dashboard"), dark: arguments.contains("--dark"))
        case "--flow-frames":
            guard arguments.count >= 2 else { print(usage); return 64 }
            return flowFrames(into: arguments[1])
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

    private static func limit(_ value: String?) -> Int32 {
        let controller = ChargeLimitController(backend: PowerUIChargeLimitBackend())
        do {
            if let value {
                guard let percent = value.lowercased() == "off" ? 100 : Int(value) else { print(usage); return 64 }
                try controller.apply(percent)
                // A limit set by hand ends any top up, the same as in the app.
                let file = JSONFile<AppState>(url: AppPaths.state)
                var saved = file.load(fallback: AppState())
                if saved.topUp.active {
                    saved.topUp.active = false
                    try file.save(saved)
                }
            }
            let state = try controller.state()
            guard state.supported else { return fail("This Mac does not offer a charge limit.") }
            describe(state)
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func topUp(_ verb: String?) -> Int32 {
        let controller = ChargeLimitController(backend: PowerUIChargeLimitBackend())
        let file = JSONFile<AppState>(url: AppPaths.state)
        var saved = file.load(fallback: AppState())
        do {
            let current = try controller.state()
            guard current.supported else { return fail("This Mac does not offer a charge limit.") }
            let action: TopUpAction
            switch verb {
            case "start":
                guard current.isLimited || saved.topUp.active else { return fail("No charge limit is set, so there is nothing to top up past.") }
                (saved.topUp, action) = TopUpPolicy.start(saved.topUp, currentLimit: current.limit)
            case "stop":
                (saved.topUp, action) = TopUpPolicy.stop(saved.topUp)
            case "status", nil:
                action = .none
            default:
                print(usage)
                return 64
            }
            if case let .setLimit(percent) = action { try controller.apply(percent) }
            try file.save(saved)
            print("top up: \(saved.topUp.active ? "on, returns to \(saved.topUp.previousLimit)%" : "off")")
            describe(try controller.state())
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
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
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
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
    private static func flowFrames(into directory: String) -> Int32 {
        let states: [(name: String, flow: PowerFlow)] = [
            ("charging", PowerFlow(adapterW: 80.4, batteryW: 20.3, plugged: true)),
            ("holding", PowerFlow(adapterW: 62.0, batteryW: 0.2, plugged: true)),
            ("battery", PowerFlow(adapterW: 0, batteryW: -22.7, plugged: false)),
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
                print("\(state.name): \(state.flow.mode.rawValue) \(FlowValues(state.flow).spoken)")
            }
        } catch {
            return fail(error.localizedDescription)
        }
        return 0
    }
}
