import AppKit
import BatteryKit
import SwiftUI

/// Command-line modes. They let a script check the app's readings and its panel without clicking anything.
enum CLI {
    static let usage = """
    BatteryMonitor                  start the menu bar app
    BatteryMonitor --dump           print the current reading and charge limit as JSON
    BatteryMonitor --limit          print the charge limit state
    BatteryMonitor --limit <n|off>  set the charge limit to a value macOS offers, or turn it off
    BatteryMonitor --snapshot <png> [--dark]
                                    draw the panel to a PNG file
    """

    @MainActor
    static func run(_ arguments: [String]) -> Int32? {
        guard let command = arguments.first else { return nil }
        switch command {
        case "--dump":
            return dump()
        case "--limit":
            return limit(arguments.dropFirst().first)
        case "--snapshot":
            guard arguments.count >= 2 else { print(usage); return 64 }
            return snapshot(to: arguments[1], dark: arguments.contains("--dark"))
        case "--help", "-h":
            print(usage)
            return 0
        default:
            return nil
        }
    }

    @MainActor
    private static func dump() -> Int32 {
        let model = BatteryModel()
        model.loadOnce()
        guard let reading = model.reading else {
            FileHandle.standardError.write(Data("No battery found\n".utf8))
            return 1
        }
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
            "healthPercent": reading.healthPercent,
            "voltageMV": reading.voltageMV,
            "amperageMA": reading.amperageMA,
            "batteryPowerW": (reading.batteryPowerW * 100).rounded() / 100,
            "menuBarTitle": BatteryText.menuBarTitle(reading),
            "detailLine": BatteryText.detailLine(reading, limit: model.limit),
            "historySamples": model.samples.count,
        ]
        output["designCycleCount"] = reading.designCycleCount
        output["timeRemainingMinutes"] = reading.timeRemainingMinutes
        output["adapterWatts"] = reading.adapterWatts
        output["systemPowerInMW"] = reading.systemPowerInMW
        output["systemLoadMW"] = reading.systemLoadMW
        output["temperatureC"] = reading.temperatureC.map { ($0 * 10).rounded() / 10 }
        if let limit = model.limit {
            output["limit"] = ["supported": limit.supported, "limit": limit.limit, "options": limit.options]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]) else { return 1 }
        print(String(decoding: data, as: UTF8.self))
        return 0
    }

    private static func limit(_ value: String?) -> Int32 {
        let controller = ChargeLimitController(backend: PowerUIChargeLimitBackend())
        do {
            if let value {
                let percent: Int
                if value.lowercased() == "off" {
                    percent = 100
                } else if let number = Int(value) {
                    percent = number
                } else {
                    print(usage)
                    return 64
                }
                try controller.apply(percent)
            }
            let state = try controller.state()
            guard state.supported else {
                print("This Mac does not offer a charge limit.")
                return 1
            }
            print("limit: \(state.limit >= 100 ? "off" : "\(state.limit)%")")
            print("options: \(state.options.map(String.init).joined(separator: " "))")
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    /// Draws the real panel, with live data, into a PNG. The window sits off screen and is never shown.
    @MainActor
    private static func snapshot(to path: String, dark: Bool) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

        let model = BatteryModel()
        model.loadOnce()

        let root = PanelView(model: model)
            .frame(width: PanelView.width)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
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
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))

        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return 1 }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
        print("wrote \(path) (\(Int(size.width)) x \(Int(size.height)) points)")
        return 0
    }
}
