# Battery Monitor

A menu bar battery monitor for one Mac, in the spirit of AlDente. It shows live readings and sets the charge limit built into macOS.

## What it does

- Menu bar: charge percentage and a battery symbol.
- Panel: charge, time left, power in from the adapter, system load, power into or out of the battery, health, cycle count, temperature, voltage.
- Charge limit: sets the limit macOS offers (80, 85, 90, 95 or off on this Mac).
- Chart: charge and battery power over the last 24 hours, from one saved reading a minute.
- Alerts: a notification when charge reaches a level you choose while plugged in, and when the battery passes a temperature you choose.

## How the charge limit works

The app sets the same limit as System Settings > Battery > Charging. macOS enforces it in firmware, so it holds while the Mac sleeps, and the app does not need to be running. It needs no admin rights and installs nothing.

It does not write SMC keys. On macOS 27 Apple reserves the charge-stop keys for its own software, and a root helper cannot write them either. That rules out limits below 80%, forced discharge and "sailing mode".

The app reaches the limit through the private PowerUI framework. A macOS update could change it. If that happens the panel says the Mac does not offer a limit, and System Settings still works.

## Build and run

```bash
Scripts/bundle
```

```bash
open "build/Battery Monitor.app"
```

## Check it

```bash
Scripts/verify
```

```bash
Scripts/verify --live-limit
```

The first builds, runs the unit tests, compares the app's readings with `pmset`, `ioreg` and `system_profiler`, runs the app for 70 seconds and draws the panel. The second also sets the limit to 80%, reads it back, and puts the limit back. If the battery is charging above 80% at the time, it also waits for charging to stop. The first one presses the menu bar item, so the panel opens for a moment while it runs. Both write `build/verify-result.json`.

## Command line

```bash
"build/Battery Monitor.app/Contents/MacOS/BatteryMonitor" --dump
```

`--limit`, `--limit 80`, `--limit off` and `--snapshot panel.png` also work.

## Where things are

- `Sources/BatteryKit`: reading the battery, the charge limit, alerts, history. No interface code.
- `Sources/BatteryMonitor`: the menu bar app and command-line modes.
- `Tests/BatteryKitTests/Fixtures`: `charging.plist` is a real capture from this Mac with the serial number left out. `discharging.plist` and `full.plist` are derived from it by `Scripts/make_fixtures.py`.
- History is saved to `~/Library/Application Support/BatteryMonitor/history.jsonl` and kept for 7 days.
