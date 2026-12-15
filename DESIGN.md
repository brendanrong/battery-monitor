---
name: Battery Monitor
description: The app's own panel, carried to page scale. Graphite ground, three colours with fixed jobs, ribbons whose thickness is watts.
colors:
  ground: "#19191b"
  sunk: "#131314"
  raised: "#242426"
  control: "#303033"
  control-hover: "#3a3a3e"
  line: "#37373b"
  text: "#f3f3f4"
  body-soft: "#d6d6da"
  quiet: "#a9a9af"
  ink-on-light: "#121213"
  adapter: "#f5ad2e"
  battery: "#40c275"
  mac: "#eb4554"
typography:
  display:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "clamp(2.5rem, 6.4vw, 5.25rem)"
    fontWeight: 700
    lineHeight: 0.98
    letterSpacing: "-0.038em"
  headline:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "clamp(1.9rem, 3.4vw, 3rem)"
    fontWeight: 700
    lineHeight: 1.04
    letterSpacing: "-0.032em"
  claim:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "clamp(1.7rem, 3vw, 2.6rem)"
    fontWeight: 700
    lineHeight: 1.06
    letterSpacing: "-0.03em"
  title:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "clamp(1.08rem, 1.5vw, 1.3rem)"
    fontWeight: 600
    lineHeight: 1.25
    letterSpacing: "-0.012em"
  body:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.55
    fontFeature: "tnum"
  small:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.55
  label:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, 'Segoe UI', Roboto, sans-serif"
    fontSize: "15px"
    fontWeight: 600
    lineHeight: 1
  mono:
    fontFamily: "ui-monospace, 'SF Mono', Menlo, Consolas, monospace"
    fontSize: "0.86em"
    fontWeight: 400
    lineHeight: 1.75
rounded:
  meter: "5px"
  bar: "10px"
  card: "16px"
  shot: "18px"
  pill: "999px"
spacing:
  gutter: "clamp(20px, 4.5vw, 72px)"
  pair-y: "clamp(40px, 7vh, 84px)"
  section-y: "clamp(56px, 10vh, 120px)"
components:
  button-primary:
    backgroundColor: "{colors.text}"
    textColor: "{colors.ink-on-light}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "0 20px"
    height: "44px"
  button-primary-hover:
    backgroundColor: "#ffffff"
  button-secondary:
    backgroundColor: "{colors.control}"
    textColor: "{colors.text}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "0 16px"
    height: "40px"
  button-secondary-hover:
    backgroundColor: "{colors.control-hover}"
  button-secondary-pressed:
    backgroundColor: "{colors.text}"
    textColor: "{colors.ink-on-light}"
  top-bar:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.quiet}"
    height: "56px"
  flow-node:
    backgroundColor: "{colors.raised}"
    textColor: "{colors.quiet}"
    rounded: "{rounded.card}"
  charge-bar:
    backgroundColor: "{colors.control}"
    textColor: "#ffffff"
    rounded: "{rounded.bar}"
    height: "34px"
  command-block:
    backgroundColor: "{colors.sunk}"
    textColor: "{colors.text}"
    typography: "{typography.mono}"
    rounded: "{rounded.card}"
---

# Design System: Battery Monitor

## Overview

**Creative North Star: "The Panel at Page Scale"**

The web surface is the macOS app's own menu bar panel, enlarged. It inherits the app's graphite ground, its raised charcoal surfaces, and the three flow colours defined in `FlowRenderer` (`Sources/BatteryMonitor/FlowView.swift`). Nothing on the page is drawn in a manner the app would not draw it: rounded ribbons whose thickness is watts, pill controls, a charge bar, the system face with tabular figures.

The system is dark only, flat, and calm. Depth comes from three graphite tones and one hairline, never from shadow. Colour is rationed: the page is greyscale except where power is being shown. Rasters are renders the app drew of itself, framed with a hairline and a soft corner.

**Key Characteristics:**
- One graphite ground with a sunk tone and a raised tone; a single 1px hairline divides.
- Three colours with fixed jobs: amber is the adapter, green is power into the battery, red is power into the Mac.
- The system face throughout, tabular figures everywhere, heavy tight headings.
- Fully rounded controls; softly rounded surfaces; no shadows, no glass.
- Motion belongs to the flow and to state changes, and stops under reduced motion.

## Colors

A greyscale graphite page that turns to colour only where power is shown.

### Primary
- **Battery Green** (`battery`): power into the battery. The green ribbon, the battery glyph, the charge bar fill, its legend swatch, the favicon.

### Secondary
- **Adapter Amber** (`adapter`): the adapter. Its glyph, its legend swatch and readout dot. Also the text selection tint at 34% opacity.

### Tertiary
- **Mac Red** (`mac`): power into the Mac. The red ribbon, the Mac glyph, its legend swatch and readout dot. Changed from blue on 2026-12-15.

### Neutral
- **Graphite Ground** (`ground`): the page, the top bar, the "does" column.
- **Sunk Graphite** (`sunk`): the flow stage, the "can't" column, the command block. One step below the ground.
- **Raised Charcoal** (`raised`): the flow's end nodes. One step above.
- **Control Charcoal** (`control`, hover `control-hover`): secondary pills, the empty track of bars and meters.
- **Hairline** (`line`): every 1px divider and frame.
- **Panel White** (`text`): headings, primary text, the primary pill, the focus ring, meter fills.
- **Soft Body** (`body-soft`): running prose under a heading. Reused across the page as a literal; it has no custom property.
- **Quiet Grey** (`quiet`): secondary prose, captions, nav links, the whole "can't" column body.
- **Ink on Light** (`ink-on-light`): text on a Panel White pill.

### Named Rules
**The Fixed Jobs Rule.** Amber, green and red each mean one thing and appear only where that thing is shown: in the flow, its glyphs, its legend, its readout, and the charge bar (green). Never use them for emphasis, links, states or decoration.

**The Red Is Not a Ground Rule.** Mac Red is a stream and a swatch. It never fills a section, a button or a banner.

**The White Does the Work Rule.** Emphasis, the primary action, focus and pressed state are all Panel White on graphite. There is no accent colour for interface.

## Typography

**Display Font:** the system face (`-apple-system`, with BlinkMacSystemFont, SF Pro Text, system-ui, Segoe UI, Roboto)
**Body Font:** the same
**Label/Mono Font:** `ui-monospace` (with SF Mono, Menlo, Consolas) for commands only

**Character:** The app is drawn in the system face, so the page is too. Identity comes from weight, tight tracking and size contrast, not from a chosen typeface. `font-variant-numeric: tabular-nums` is set on the body so changing watt figures do not shift.

### Hierarchy
- **Display** (700, `clamp(2.5rem, 6.4vw, 5.25rem)`, 0.98, -0.038em): the one page headline.
- **Headline** (700, `clamp(1.9rem, 3.4vw, 3rem)`, 1.04, -0.032em): closing section headings.
- **Claim** (700, `clamp(1.7rem, 3vw, 2.6rem)`, 1.06, -0.03em, max 18ch): each "It does" statement.
- **Title** (600, `clamp(1.08rem, 1.5vw, 1.3rem)`, 1.25, -0.012em, max 26ch): each "It can't" statement and the ledger column heads.
- **Body** (400, 17px, 1.55): prose, capped at 62ch (46ch in the narrow column).
- **Small** (400, 14.5 to 15.5px): captions, readouts, nav, footers, in Quiet Grey.
- **Label** (600, 14 to 16px, line-height 1): text inside pills.
- **Mono** (0.86em, 1.75): the build commands.

### Named Rules
**The Tabular Rule.** Every figure is tabular. A number that changes must not move its neighbours.

**The Two Weights of Claim Rule.** What the app does is set large and bold in white; what it can't is set small, semibold, with quiet body. The size difference carries the ledger; do not equalise them.

## Layout

Full-bleed bands with one fluid gutter (`clamp(20px, 4.5vw, 72px)`) on both sides; there is no centred max-width container. Prose is held by measure (62ch, 54ch, 46ch), not by a column grid.

- **Top bar**: sticky, 56px, ground colour, hairline below.
- **Flow band**: sunk, hairlines above and below. A three-column stage (`clamp(64px, 8vw, 112px)` node column, fluid track, node column), `clamp(250px, 40vh, 400px)` tall, with a readout row under a hairline.
- **Ledger**: two columns split at 58%, the left on ground and the right on sunk, each pair closed by a hairline, with sticky column heads under the top bar. Pair padding is `clamp(40px, 7vh, 84px)` vertically.
- **Closing band**: two equal columns, `clamp(56px, 10vh, 120px)` vertical padding.
- **At 860px and below**: the ledger stacks to one column, the column heads are dropped, the "can't" block becomes a sunk panel under its claim, the closing band stacks, and the wide render scrolls sideways inside its own frame.

## Elevation & Depth

Flat. There are no shadows anywhere in the build. Depth is tonal: sunk, ground, raised, control, in that order, separated where needed by the 1px hairline. The sticky bar and sticky ledger heads are opaque ground, not translucent.

### Named Rules
**The Three Tones Rule.** A surface is sunk, ground or raised. If something needs to stand out more than that, it needs a hairline or more space, not a shadow.

## Shapes

Controls are fully round (999px). Surfaces are softly rounded: 16px for flow nodes and the command block, 18px for app renders. Bars are 10px, meters 5px, legend swatches 3px. Ribbons are filled bands with a corner radius of up to 5px at each end and a bezier S-curve between source and destination. Frames are a 1px hairline; nothing has a thick or coloured border.

## Components

### Buttons
- **Shape:** full pill (999px).
- **Primary:** Panel White ground, Ink on Light text, 44px tall, 20px side padding. One per view.
- **Hover / Focus:** hover goes to pure white and lifts 1px (0.25s, `cubic-bezier(0.16, 1, 0.3, 1)`); focus is a 2px Panel White outline offset 3px, shared by every focusable element.
- **Secondary:** Control Charcoal ground, Panel White text, 40px tall (34px inside the command block header); hover is Control Hover. In a choice group the pressed one inverts to Panel White with Ink on Light text.

### Navigation
- Sticky 56px top bar: the mark (a white battery glyph with a bolt cut out, plus the name at weight 650) on the left; three in-page links on the right at 15px in Quiet Grey, Panel White on hover, no underline. At 860px and below the first link is hidden.

### Containers
- **Command block:** Sunk ground, hairline frame, 16px radius; a header row with a quiet note and a Copy pill, a hairline, then the commands in mono.
- **App render:** the image itself with a hairline frame and 18px radius, a quiet caption beneath. No device chrome is added around it.
- **Rule list:** plain items in an auto-fill grid (210px minimum), each closed by a hairline.

### Power Flow (signature)
A canvas between an adapter node on the left and battery and Mac nodes on the right. Ribbon thickness is watts on a fixed scale where 80% of the stage height is 90 W. Each ribbon runs from 62% opacity at the source to full colour at the destination, with one soft white band (22% at its centre) drifting toward the destination, faster at higher watts. Figures sit inside a ribbon at 24px thick or more, above it otherwise. Drawn at 24 frames a second, values gliding with a 0.25s time constant; destination nodes follow their ribbon (0.6s). Paused off-screen. Under reduced motion the band is removed and values step once a second.

### Charge Bar
A 34px Control Charcoal track, 10px radius, with a Battery Green fill and the percentage in white bold at its left edge. The fill width eases over 0.7s.

### Meter
A 14px Control Charcoal track, 5px radius, with a Panel White fill, the value beside it in semibold. Used for measured quantities that are not power; state the scale in a note.

### Legend and Readout
A swatch (26 by 9px, 3px radius, in the legend; a 9px dot in the readout) followed by a quiet label, and in the readout a Panel White figure.

## Do's and Don'ts

### Do:
- **Do** take the three flow colours from `FlowRenderer` in the app; if the app changes one, the page follows.
- **Do** build depth from sunk, ground and raised graphite with a 1px hairline.
- **Do** keep figures tabular and state the unit and the scale beside any bar or ribbon.
- **Do** use Panel White for the primary action, focus and pressed state.
- **Do** show the app with renders it drew of itself, framed by a hairline at 18px radius.
- **Do** honour reduced motion: no drifting band, no easing, values step.

### Don't:
- **Don't** use Mac Red as a page, section or button ground.
- **Don't** use amber, green or red for links, emphasis, warnings or decoration.
- **Don't** add shadows, glow, glass or translucent bars.
- **Don't** set gradient text. The only gradients are inside ribbons, as the app draws them, and the hard two-tone split behind the ledger.
- **Don't** introduce a second typeface or a light theme; the app has neither.
- **Don't** add a ribbon, colour or glyph for something the app does not measure.
