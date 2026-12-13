import AppKit

// Command-line modes (`--dump`, `--limit`, `--topup` and so on) run and exit. Anything else starts the menu bar app.
MainActor.assumeIsolated {
    if let exitCode = CLI.run(Array(CommandLine.arguments.dropFirst())) {
        exit(exitCode)
    }

    // Only one copy runs. A second launch passes its arguments to the first, which acts on them.
    // The verify script sets BATTERY_MONITOR_ALLOW_SECOND_INSTANCE so its test runs do not disturb a copy in use.
    if let identifier = Bundle.main.bundleIdentifier,
       ProcessInfo.processInfo.environment["BATTERY_MONITOR_ALLOW_SECOND_INSTANCE"] == nil {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { $0.processIdentifier != me }
        if !others.isEmpty {
            DistributedNotificationCenter.default().postNotificationName(
                AppDelegate.commandName, object: CommandLine.arguments.dropFirst().joined(separator: "\n"),
                userInfo: nil, deliverImmediately: true
            )
            exit(0)
        }
    }

    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
