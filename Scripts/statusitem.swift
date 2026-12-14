import AppKit
import ApplicationServices
import CoreGraphics

// Usage: statusitem <pid> [--press [--hold <seconds>]]
// Looks at a running app from the outside, through the accessibility API, and prints JSON:
// its menu bar item, whether it shows a Dock icon and, with --press, whether a press opens the panel and a second closes it.
// The process running this needs accessibility permission.
guard CommandLine.arguments.count >= 2, let pid = Int32(CommandLine.arguments[1]) else {
    print("usage: statusitem <pid> [--press]")
    exit(64)
}
let press = CommandLine.arguments.contains("--press")
/// Seconds to leave the panel open before closing it again, so something else can be measured meanwhile.
var hold = 0.4
if let flag = CommandLine.arguments.firstIndex(of: "--hold"), flag + 1 < CommandLine.arguments.count,
   let seconds = Double(CommandLine.arguments[flag + 1]) {
    hold = seconds
}

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}

func size(_ element: AXUIElement) -> CGSize {
    var result = CGSize.zero
    if let value = attribute(element, kAXSizeAttribute) {
        AXValueGetValue(value as! AXValue, .cgSize, &result)
    }
    return result
}

func position(_ element: AXUIElement) -> CGPoint {
    var result = CGPoint.zero
    if let value = attribute(element, kAXPositionAttribute) {
        AXValueGetValue(value as! AXValue, .cgPoint, &result)
    }
    return result
}

var output: [String: Any] = ["trusted": AXIsProcessTrusted()]
let running = NSRunningApplication(processIdentifier: pid)
switch running?.activationPolicy {
case .regular?: output["activationPolicy"] = "regular"
case .accessory?: output["activationPolicy"] = "accessory"
case .prohibited?: output["activationPolicy"] = "prohibited"
default: output["activationPolicy"] = "unknown"
}
output["bundleIdentifier"] = running?.bundleIdentifier ?? ""

// With the screen locked, macOS shows no menu bar items for any app, so nothing here can be checked.
if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
    output["screenLocked"] = (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
}

// With a full-screen app or a screen share in front, macOS hides the menu bar and reports no items for
// any app. Control Center always has items when the bar is showing, so it is the reference.
if let controlCenter = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first,
   let bar = attribute(AXUIElementCreateApplication(controlCenter.processIdentifier), "AXExtrasMenuBar") {
    output["menuBarShowing"] = !children(bar as! AXUIElement).isEmpty
} else if AXIsProcessTrusted() {
    output["menuBarShowing"] = false
}

// Where the notch ends on the main screen, if it has one: items left of this are hidden behind it.
if let clear = NSScreen.main?.auxiliaryTopRightArea {
    output["notchRight"] = Int(clear.minX)
}

let app = AXUIElementCreateApplication(pid)
var items: [AXUIElement] = []
if let extras = attribute(app, "AXExtrasMenuBar") {
    items = children(extras as! AXUIElement)
}
output["menuBarItems"] = items.map { item -> [String: Any] in
    let origin = position(item)
    let extent = size(item)
    return [
        "title": attribute(item, kAXTitleAttribute) as? String ?? "",
        "description": attribute(item, kAXDescriptionAttribute) as? String ?? "",
        "x": Int(origin.x), "y": Int(origin.y), "width": Int(extent.width), "height": Int(extent.height),
    ]
}

// Ordinary windows the window server is showing for this process. This reads owners and frames only,
// never window contents, so it needs no screen recording permission.
let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
output["windows"] = listed.compactMap { window -> [String: Any]? in
    guard (window[kCGWindowOwnerPID as String] as? Int32) == pid,
          (window[kCGWindowLayer as String] as? Int) == 0,
          let bounds = window[kCGWindowBounds as String] as? [String: Any]
    else { return nil }
    return ["width": (bounds["Width"] as? NSNumber)?.intValue ?? 0, "height": (bounds["Height"] as? NSNumber)?.intValue ?? 0]
}

func panelIsOpen() -> Bool {
    // A popover is not in the app's window list. It is the app's focused window while open.
    // Only its presence is checked: walking its contents takes focus and makes a transient popover close.
    attribute(app, kAXFocusedWindowAttribute) != nil
        || !(attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).isEmpty
}

if press, let item = items.first {
    let pressed = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    // Look straight away and keep looking for a second. The panel closes by design on any click
    // elsewhere, so on a Mac that is in use it may only be open for a moment.
    var foundOpen = false
    for _ in 0..<10 where !foundOpen {
        foundOpen = panelIsOpen()
        if !foundOpen { Thread.sleep(forTimeInterval: 0.1) }
    }
    output["panel"] = ["pressed": pressed, "foundOpen": foundOpen]
    Thread.sleep(forTimeInterval: hold)
    // Press again only if it is still open, so the screen is left as it was.
    if panelIsOpen() {
        _ = AXUIElementPerformAction(item, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 0.6)
    }
    output["closedAgain"] = !panelIsOpen()
}

let data = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
