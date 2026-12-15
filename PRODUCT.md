# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Stack

delegated: one static HTML file with its styles inline and no build step. The page ships in the repo's `docs` folder and has to open straight from disk. The owner was asked who the page is for and where it lives, not which stack; this choice was left to the builder.

## Users

Mac owners who want to see where their laptop's power is going and to cap how far the battery charges. The owner confirmed on 2026-12-15 that the landing page is for anyone, public. The app itself was built for and tested on one Mac: a MacBook Pro with an M5 Max chip on macOS 27.

## Product Purpose

Battery Monitor is a macOS menu bar app in the spirit of AlDente. It shows power moving between the adapter, the battery and the Mac as an animated flow with live watt figures, and it sets the charge limit that is built into macOS. Success is a glance: open the panel and know what the battery is doing and why.

## Positioning

The power flow is the centrepiece: stream thickness is watts on a fixed scale, one colour per destination, figures read from the Mac's own power sensors every second. The charge limit uses the limit macOS already has, so the app needs no helper tool and no admin password.

## Operating Context

- A menu bar item (a battery shape with the charge inside it), a small panel that drops from it, and a dashboard window with graphs, specifications, the apps using the most power, schedules and settings.
- Eight Shortcuts actions.
- Installed by building from source with Xcode and `Scripts/bundle`. There is no signed download.
- The source is in a public GitHub repository, and the landing page is served from its `docs` folder by GitHub Pages, both since 2026-12-15. The page follows the look of the owner's other app pages (Radish, Plum).

## Capabilities and Constraints

- Charge limit options are the ones macOS offers: 80, 85, 90, 95 and 100 percent. No lower limits, no forced discharge, no calibration, no MagSafe light control: on the Mac this was built on, the controls for those are missing or closed to an ordinary app.
- The limit is set through a private macOS framework (PowerUI). Apple can change it without notice.
- Top Up charges to 100 percent once and puts the limit back when the Mac is unplugged.
- Schedules can set a limit or start a Top Up at a time of day.
- Readings: charge, health as macOS reports it, cycle count, temperature, adapter power, battery power, what the Mac is using.
- Not decided by the owner: any licence, any version numbering beyond the 0.2.0 in the app's Info.plist.

## Evidence on Hand

- Real renders drawn by the app itself: `BatteryMonitor --snapshot <png> [--dashboard] [--dark]` and `BatteryMonitor --icon <png> <percent> [--charging]`.
- Measurements from `Scripts/verify` on this Mac (figures within 0.01 W of the sensors, CPU use with the panel open and closed).
- The commit history from 2026-12-13 to 2026-12-15, the source for release notes.
- No users other than the owner, no testimonials, no download counts, no benchmarks against other apps. None may be invented.

## Product Principles

1. Show the mechanism, not a number in a box: the flow is the product.
2. Calm by default. The panel holds five things; everything else is in the window.
3. Say what is true about limits. If macOS forbids something, say so plainly.
4. Cost nothing when closed.
