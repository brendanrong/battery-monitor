# Battery Monitor

A menu bar battery monitor for one Mac, in the spirit of AlDente. It shows where the power is going as a live flow, and sets the charge limit built into macOS.

## What it does

- **Menu bar:** a battery symbol and the charge. Battery power and temperature can be added in Settings.
- **Panel:** the charge limit, a Top Up button, the charge bar, one sentence saying what is happening, and the animated power flow.
- **Dashboard window:** the flow at full width, graphs of charge, battery power and temperature over 24 hours, specifications, the apps using the most power, and keep awake.
- **Schedule:** set the charge limit or start a Top Up at a set time, daily, on weekdays or on chosen days.
- **Settings:** open at login, menu bar items, alerts, keep awake rules.

## The power flow

Stream width is watts, on a fixed scale where the full height is 90 W. A stream is green when the power goes into the battery and blue when it goes to the Mac. Light drifts along each stream in the direction of the power, faster when more is flowing. The animation runs only while the panel or the window is showing, and stops if Reduce Motion is on.

The four shapes: charging (the adapter feeds the battery and the Mac), holding (the adapter feeds the Mac, the battery rests), on battery, and charger too weak (the battery covers what the adapter cannot).

The flow does not split the Mac's use into chip and everything else. The chip's CPU energy counters read zero for a normal user on macOS 27.

## How the charge limit works

The app sets the same limit as System Settings > Battery > Charging. macOS enforces it in firmware, so it holds while the Mac sleeps and while this app is closed. It needs no admin rights and installs nothing.

Top Up lifts the limit to 100% once and puts it back when the Mac is unplugged. The app has to be running to put it back.

The app does not write SMC keys. On this Mac the classic charge-stop keys are missing, and the newer limit keys refuse a normal user. The open-source `batt` project reports that macOS 27 reserves them for Apple's own software, even for root. That was not tested here. It rules out limits below 80%, discharging on the adapter, calibration, sailing mode, pausing for heat and MagSafe light control.

The app reaches the limit through the private PowerUI framework. A macOS update could change it. If that happens the panel says the Mac does not offer a limit, and System Settings still works.

## Health and temperature

- **Health** is the figure macOS shows in System Settings, read from `system_profiler` at launch and every six hours. macOS smooths it.
- **Maximum capacity** is what the battery measures now against its design capacity. It moves by a point or two with charge and temperature.
- **Temperature** comes from the battery pack's own gauge. The SMC cell sensors are a fallback.

## Decisions worth knowing

- The heat alert defaults to 40 °C, not the 35 °C first agreed. This battery sits at 34 to 37 °C on the adapter, so 35 °C would alert all the time. Change it in Settings.
- "Open at login" registers a login item with macOS, and only when you turn it on.
- On first launch the app asks macOS for a place near the system menu bar items. A new item otherwise goes to the far left, where the notch hides it once the bar is full. After that, hold Command and drag it where you like.
- Real Shortcuts actions are not built. They need an Xcode project build next to this package, and there was no way to confirm from a script that they show up in Shortcuts. The command line covers the same actions from a "Run Shell Script" step.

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

The first builds, runs the unit tests, compares the app's readings with `pmset`, `ioreg` and `system_profiler`, draws the flow in each state, and runs the real app twice (about three minutes, with the panel and the window opening for a few seconds). The second also sets the limit to 80%, runs a Top Up, and puts the limit back. If the battery is charging above 80% at the time, it also waits for charging to stop. Both write `build/verify-result.json`. Files the app saves during the checks go to a temporary folder.

## Command line

```bash
"build/Battery Monitor.app/Contents/MacOS/BatteryMonitor" --help
```

`--dump`, `--limit`, `--limit 80`, `--limit off`, `--topup start`, `--topup stop`, `--energy`, `--snapshot panel.png` and `--flow-frames folder` run and exit. `--open-dashboard` and `--keep-awake 60` start the app.

## Where things are

- `Sources/BatteryKit`: reading the battery, the flow, the charge limit, Top Up, schedules, keep awake, energy use, alerts, history. No interface code.
- `Sources/BatteryMonitor`: the menu bar item, the panel, the dashboard window and the command-line modes.
- `Tests/BatteryKitTests/Fixtures`: three real captures from this Mac (charging, full, on battery) with the serial number left out. `Scripts/capture_fixture` saves a new one.
- Settings, schedules and history are saved in `~/Library/Application Support/BatteryMonitor`. History is kept for 7 days.
