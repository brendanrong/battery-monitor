import AppKit

// Command-line modes (`--dump`, `--limit`, `--snapshot`) run and exit. Anything else starts the menu bar app.
MainActor.assumeIsolated {
    if let exitCode = CLI.run(Array(CommandLine.arguments.dropFirst())) {
        exit(exitCode)
    }
    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
