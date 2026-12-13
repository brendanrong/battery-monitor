import AppKit
import BatteryKit
import Observation
import SwiftUI

/// The menu bar item and the panel that drops from it.
/// This is an AppKit status item with a target and action, so a click, a keyboard press and an
/// accessibility press all open the panel the same way.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let model = BatteryModel.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.setAccessibilityLabel("Battery Monitor")
        }
        statusItem = item

        let host = NSHostingController(rootView: PanelView(model: model).frame(width: PanelView.width))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        model.start(promptForNotifications: !CommandLine.arguments.contains("--no-prompts"))
        trackLabel()
    }

    /// Redraws the menu bar text whenever the reading changes.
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
        let title = BatteryText.menuBarTitle(reading)
        if button.title != title { button.title = title }
        let symbol = BatteryText.symbolName(reading)
        if button.image?.name() != symbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            image?.setName(symbol)
            button.image = image
        }
    }

    @objc private func togglePanel(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem?.button {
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
        Trace.panelOpened(popover.contentViewController?.view)
    }

    func popoverDidClose(_ notification: Notification) {
        model.setPanelVisible(false)
        Trace.panelClosed()
    }
}

/// Test hook. When `BATTERY_MONITOR_TRACE` names a file, the app appends one JSON line each time the panel
/// opens or closes, so a script can confirm a press really showed it. It does nothing otherwise.
@MainActor
enum Trace {
    private static let path = ProcessInfo.processInfo.environment["BATTERY_MONITOR_TRACE"]

    static func panelOpened(_ view: NSView?) {
        guard let path, !path.isEmpty else { return }
        var line: [String: Any] = ["event": "panelOpened"]
        if let view, let window = view.window {
            line["width"] = Int(view.bounds.width)
            line["height"] = Int(view.bounds.height)
            line["visible"] = window.isVisible
            line["onScreen"] = window.screen != nil
        }
        write(line, to: path)
    }

    static func panelClosed() {
        guard let path, !path.isEmpty else { return }
        write(["event": "panelClosed"], to: path)
    }

    private static func write(_ line: [String: Any], to path: String) {
        var line = line
        line["t"] = Date().timeIntervalSince1970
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
