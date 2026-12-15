import AppKit
import BatteryKit
import Observation
import SwiftUI

/// The menu bar item, the panel that drops from it, and the dashboard window.
/// The item is an AppKit status item with a target and action, so a click, a keyboard press and an
/// accessibility press all open the panel the same way.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var dashboard: NSWindow?
    private let model = BatteryModel.shared
    private static let itemName = "BatteryMonitor"

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A new menu bar item goes to the far left, where a notch hides it once the bar is full.
        // On first launch, ask for a place near the system items instead. After that the place is the user's:
        // macOS saves it under this name whenever they drag the item.
        let positionKey = "NSStatusItem Preferred Position \(Self.itemName)"
        if UserDefaults.standard.object(forKey: positionKey) == nil {
            UserDefaults.standard.set(300.0, forKey: positionKey)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.itemName
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemPressed(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.setAccessibilityLabel("Battery Monitor")
        }
        statusItem = item

        popover.contentViewController = Self.emptyController()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        model.start(promptForNotifications: !CommandLine.arguments.contains("--no-prompts"))
        trackLabel()
        handle(arguments: CommandLine.arguments)
        // A second launch hands its arguments to this one and exits (see main.swift).
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(commandFromSecondLaunch(_:)), name: Self.commandName, object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    static let commandName = Notification.Name("local.battery-monitor.command")

    @objc private func commandFromSecondLaunch(_ notification: Notification) {
        handle(arguments: (notification.object as? String)?.components(separatedBy: "\n") ?? [])
    }

    private func handle(arguments: [String]) {
        if arguments.contains("--open-dashboard") {
            openDashboard()
        }
        if let flag = arguments.firstIndex(of: "--keep-awake"), flag + 1 < arguments.count,
           let minutes = Int(arguments[flag + 1]), minutes > 0 {
            model.startKeepAwake(minutes: minutes)
        }
    }

    /// Redraws the menu bar text whenever the reading or the menu bar settings change.
    private func trackLabel() {
        withObservationTracking {
            updateLabel()
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackLabel() }
        }
    }

    private func updateLabel() {
        guard let button = statusItem?.button else { return }
        let reading = model.reading
        let settings = model.settings
        // Everything the item says, for VoiceOver and for anything reading it from outside.
        let spoken = BatteryText.menuBarTitle(
            reading, showPercent: settings.menuBarShowsPercent, showPower: settings.menuBarShowsPower,
            showTemperature: settings.menuBarShowsTemperature
        )
        // With the percentage on, it is drawn inside the battery shape, so the text beside it leaves it out.
        let inside = settings.menuBarShowsPercent && reading != nil
        let title = inside
            ? BatteryText.menuBarTitle(reading, showPercent: false, showPower: settings.menuBarShowsPower,
                                       showTemperature: settings.menuBarShowsTemperature)
            : spoken
        if button.title != title { button.title = title }
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.setAccessibilityTitle(spoken)
        if inside, let reading {
            let charging = reading.state == .charging
            if button.image?.name() != MenuBarIcon.name(percent: reading.percent, charging: charging) {
                button.image = MenuBarIcon.image(percent: reading.percent, charging: charging)
            }
        } else {
            let symbol = BatteryText.symbolName(reading)
            if button.image?.name() != symbol {
                let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                image?.setName(symbol)
                button.image = image
            }
        }
    }

    /// The panel is built each time it opens and dropped when it closes, so nothing in it runs while hidden.
    private func makePanel() -> NSViewController {
        let panel = PanelView(model: model) { [weak self] in self?.openDashboard() }
        let host = NSHostingController(rootView: panel.frame(width: PanelView.width))
        host.sizingOptions = .preferredContentSize
        return host
    }

    private static func emptyController() -> NSViewController {
        let controller = NSViewController()
        controller.view = NSView()
        return controller
    }

    @objc private func statusItemPressed(_ sender: Any?) {
        if NSApplication.shared.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePanel(sender)
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Dashboard", action: #selector(openDashboardFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Battery Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    private func togglePanel(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem?.button {
            popover.contentViewController = makePanel()
            // Size the panel to its content first, so it opens at full size instead of growing into it.
            if let view = popover.contentViewController?.view {
                view.layoutSubtreeIfNeeded()
                popover.contentSize = view.fittingSize
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // A transient popover only closes on an outside click when its app is active.
            NSApplication.shared.activate()
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        model.setPanelVisible(true)
        Trace.event("panelOpened", size: popover.contentViewController?.view.bounds.size,
                    visible: popover.contentViewController?.view.window?.isVisible)
    }

    func popoverDidClose(_ notification: Notification) {
        // Throw the panel's views away. A hidden panel that is merely told to pause can keep animating,
        // because a view that is off screen does not always receive the change.
        popover.contentViewController = Self.emptyController()
        model.setPanelVisible(false)
        Trace.event("panelClosed")
    }

    // MARK: Dashboard

    @objc private func openDashboardFromMenu() {
        openDashboard()
    }

    func openDashboard() {
        if popover.isShown { popover.performClose(nil) }
        if dashboard == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = "Battery Monitor"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: DashboardView(model: model))
            window.setFrameAutosaveName("BatteryMonitorDashboard")
            if window.frame.origin == .zero { window.center() }
            window.delegate = self
            dashboard = window
        }
        model.setDashboardVisible(true)
        dashboard?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
        Trace.event("dashboardOpened", size: dashboard?.frame.size, visible: dashboard?.isVisible)
    }

    func windowWillClose(_ notification: Notification) {
        model.setDashboardVisible(false)
        Trace.event("dashboardClosed")
        // Let go of the window once it has finished closing, so its views stop too. It is rebuilt when next opened.
        DispatchQueue.main.async { [weak self] in
            self?.dashboard?.delegate = nil
            self?.dashboard = nil
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        model.setDashboardVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        model.setDashboardVisible(true)
    }
}

/// Test hook. When `BATTERY_MONITOR_TRACE` names a file, the app appends one JSON line each time the panel
/// or the dashboard opens or closes, and one for each reading it takes, so a script can confirm what
/// really happened and when. It does nothing otherwise.
@MainActor
enum Trace {
    private static let path = ProcessInfo.processInfo.environment["BATTERY_MONITOR_TRACE"]

    static func event(_ name: String, size: CGSize? = nil, visible: Bool? = nil) {
        guard let path, !path.isEmpty else { return }
        var line: [String: Any] = ["event": name, "t": Date().timeIntervalSince1970]
        if let size {
            line["width"] = Int(size.width)
            line["height"] = Int(size.height)
        }
        if let visible { line["visible"] = visible }
        write(line, to: path)
    }

    /// The power figures of a reading the running app has just taken.
    static func reading(_ reading: BatteryReading) {
        guard let path, !path.isEmpty else { return }
        let flow = PowerFlow(reading)
        write(["event": "reading", "t": reading.timestamp.timeIntervalSince1970,
               "adapterW": flow.adapterW, "batteryW": flow.batteryW, "macW": flow.macW], to: path)
    }

    private static func write(_ line: [String: Any], to path: String) {
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        if let handle = FileHandle(forWritingAtPath: path) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
