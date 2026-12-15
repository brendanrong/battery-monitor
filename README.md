# Battery Monitor

A menu bar battery monitor for one Mac, in the spirit of AlDente. It shows where the power is going as an animated flow, and sets the charge limit built into macOS.

The landing page, with what the app does, what it cannot do, how to build it and the release notes, is `docs/index.html`. Open it in a browser.

## What it does

- **Menu bar:** a battery shape with the charge written inside it, and a bolt while charging. Battery power and temperature can be added beside it in Settings. With the percentage switched off, it is a plain battery symbol.
- **Panel:** the charge limit, a Top Up button, the charge bar, one sentence saying what is happening, and the power flow.
- **Dashboard window:** the flow at full width, graphs of charge, battery power and temperature over 24 hours, specifications, the apps using the most power, and keep awake.
- **Schedule:** set the charge limit or start a Top Up at a set time, daily, on weekdays or on chosen days.
- **Settings:** open at login, menu bar items, alerts, keep awake rules.
- **Shortcuts:** eight actions for the Shortcuts app.

## The power flow

Stream thickness is watts, on a fixed scale where the full height is 90 W. A stream is green when the power goes into the battery and red when it goes to the Mac. Light drifts along each stream in the direction of the power, faster when more is flowing. The animation runs only while the panel or the window is showing. With Reduce Motion on, nothing drifts and the streams change size at once.

The four shapes: charging (the adapter feeds the battery and the Mac), holding (the adapter feeds the Mac, the battery rests), on battery, and charger too weak (the battery covers what the adapter cannot).

The numbers come from two of the Mac's own power sensors, read through the System Management Controller: adapter power in (`PDTR`) and battery power (`SBAP`). What the Mac uses is the first less the second, so the three always add up. The sensors change about once a second, and the app reads them every second while the panel or the window is open and every 10 seconds otherwise. macOS keeps a copy of the same figures in the battery's registry entry (what `ioreg` shows), but refreshes it only every half minute or so, which made the first version feel slow. That copy is still the fallback on a Mac without the sensors. Reading the sensors needs no special rights, and the app never writes to them.

A battery flow under 1.5 W is treated as resting and not drawn, so while holding, the single stream shows what the Mac uses and can differ from the adapter figure by up to that much. Whether the battery counts as charging, and the charge itself, still come from macOS and can trail the flow by up to half a minute after a change.

The flow does not split the Mac's use into chip and everything else. The chip's CPU energy counters read zero for a normal user on macOS 27.

## How the charge limit works

The app sets the same limit as System Settings > Battery > Charging. macOS enforces it in firmware, so it holds while the Mac sleeps and while this app is closed. It needs no admin rights and installs nothing.

Top Up lifts the limit to 100% once and puts it back when the Mac is unplugged after charging. Started while unplugged, for example by a schedule the night before a trip, it waits for the next charge. The app has to be running to put the limit back.

The app does not write SMC keys. On this Mac the classic charge-stop keys are missing, and the newer limit keys refuse a normal user. The open-source `batt` project reports that macOS 27 reserves them for Apple's own software, even for root. That was not tested here. It rules out limits below 80%, calibration, sailing mode, pausing for heat and MagSafe light control.

Discharging happens only the way macOS does it: when the charge is above the limit, macOS runs the Mac from the battery, still plugged in, until the charge comes down to the limit. The panel says so while it lasts.

The app reaches the limit through the private PowerUI framework. A macOS update could change it. If that happens the panel says the Mac does not offer a limit, and System Settings still works.

## Shortcuts

Built with `Scripts/bundle`, the app carries these actions: Set Charge Limit, Get Charge Limit, Top Up, Stop Top Up, Get Battery Percentage, Get Battery Temperature, Get Battery State, Keep Mac Awake. They use the same code as the panel and the command line.

They are checked by reading the action list from the built app. The owner has seen all eight listed in the Shortcuts app. Nobody has yet run one from there.

The build goes through Xcode's build system (using `xcodegen` and `project.yml`), because that is what writes the action list into the app. Without `xcodegen`, `Scripts/bundle` falls back to a plain package build with no Shortcuts actions.

## Health, temperature and energy

- **Health** is the figure macOS shows in System Settings, read from `system_profiler` at launch and every six hours. macOS smooths it.
- **Maximum capacity** is what the battery measures now against its design capacity. It moves by a point or two with charge and temperature.
- **Temperature** comes from the battery pack's own gauge. The SMC cell sensors are a fallback.
- **Using the most power** adds up each app's processes from the energy macOS charges to them. Only your own processes can be read, so system processes owned by root are left out.

## Decisions worth knowing

- The heat alert defaults to 40 °C, not the 35 °C first agreed. This battery sits at 32 to 37 °C in normal use and reached 39.6 °C while charging from low, so 35 °C would alert all the time and 40 °C is only just clear of a hard charge. Change it in Settings.
- "Open at login" registers a login item with macOS, and only when you turn it on.
- On first launch the app asks macOS for a place near the system menu bar items, by writing `NSStatusItem Preferred Position BatteryMonitor` to its own preferences. A new item otherwise goes to the far left, where the notch hides it once the bar is full. After that, hold Command and drag it where you like.
- Only one copy runs. Opening the app again passes any options to the copy already running.
- A Top Up started while unplugged waits for the next charge, and ends when the Mac is unplugged after that. The sentence in the panel says when one is waiting.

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

The first builds, runs the unit tests, compares the app's readings with `pmset`, `ioreg`, `system_profiler` and the Mac's power sensors (sampled by `Scripts/sensors.swift`, which shares no code with the app), measures the flow drawing, and runs the real app several times (about five minutes, with the panel and the window opening for a few seconds). The second also sets the limit to 80%, runs Top Ups, and puts the limit back. If the battery is charging above 80% at the time, it also waits for charging to stop. Both write `build/verify-result.json`. A check is skipped only when it cannot be run at all (no accessibility permission, the battery not charging above 80%, the panel closed early by a click, an idle Mac for the energy list), and a run with skips ends as INCOMPLETE, not PASS. If the app's menu bar item is missing, the menu bar checks fail: macOS drops items that do not fit when the bar is full. Do not run the checks during a call: they open the panel and the dashboard window for a few seconds.

Settings, schedules and history saved during the checks go to a temporary folder. Two things still go to the app's own macOS preferences: where its menu bar item sits and where its window was.

## Command line

```bash
"build/Battery Monitor.app/Contents/MacOS/BatteryMonitor" --help
```

`--dump`, `--limit`, `--limit 80`, `--limit off`, `--topup start`, `--topup stop`, `--setting menu-bar-power on`, `--energy`, `--snapshot panel.png` and `--flow-frames folder` run and exit. `--open-dashboard` and `--keep-awake 60` start the app, or pass the request to the copy already running.

## Where things are

- `Sources/BatteryKit`: reading the battery, the flow, the charge limit, Top Up, schedules, keep awake, energy use, alerts, history. No interface code.
- `Sources/BatteryMonitor`: the menu bar item, the panel, the dashboard window, the Shortcuts actions and the command-line modes.
- `Tests/BatteryKitTests/Fixtures`: three real captures from this Mac (charging, full, on battery) with the serial number left out. `Scripts/capture_fixture` saves a new one.
- `project.yml`: the Xcode project description `Scripts/bundle` builds from. `Package.swift` builds and tests the library on its own.
- Settings, schedules and history are saved in `~/Library/Application Support/BatteryMonitor`. History is kept for 7 days.
