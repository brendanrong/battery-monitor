import BatteryKit
import SwiftUI

/// The three streams a Mac can have: adapter to battery, adapter to Mac, battery to Mac.
struct FlowValues: Equatable {
    var adapterToBattery = 0.0
    var adapterToMac = 0.0
    var batteryToMac = 0.0

    init(adapterToBattery: Double = 0, adapterToMac: Double = 0, batteryToMac: Double = 0) {
        self.adapterToBattery = adapterToBattery
        self.adapterToMac = adapterToMac
        self.batteryToMac = batteryToMac
    }

    init(_ flow: PowerFlow) {
        adapterToBattery = flow.watts(from: .adapter, to: .battery)
        adapterToMac = flow.watts(from: .adapter, to: .mac)
        batteryToMac = flow.watts(from: .battery, to: .mac)
    }

    var all: [Double] { [adapterToBattery, adapterToMac, batteryToMac] }

    var spoken: String {
        var parts: [String] = []
        if adapterToBattery >= 1 { parts.append("\(BatteryText.watts(adapterToBattery)) from the adapter into the battery") }
        if adapterToMac >= 1 { parts.append("\(BatteryText.watts(adapterToMac)) from the adapter to the Mac") }
        if batteryToMac >= 1 { parts.append("\(BatteryText.watts(batteryToMac)) from the battery to the Mac") }
        return parts.isEmpty ? "No power is flowing" : parts.joined(separator: ", ")
    }
}

/// The diagram as the panel and the window show it. Stream widths ease to new values, unless
/// Reduce Motion is on, in which case they change at once and nothing drifts.
struct LiveFlow: View {
    var values: FlowValues
    var active: Bool

    var body: some View {
        FlowDiagram(values: values, active: active)
    }
}

/// Light drifts along each stream in the direction the power is going, faster when more is flowing.
/// The streams ease toward new values inside the same 24 frames a second that move the light. A SwiftUI
/// animation would redraw at the screen's full rate for as long as it runs, and with a new value every
/// second that is nearly always.
struct FlowDiagram: View {
    var values: FlowValues
    /// False while the panel or window holding the diagram is not showing. The animation stops, so it costs nothing.
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = FlowClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || !active)) { timeline in
            if reduceMotion {
                FlowCanvas(values: values, phases: [0, 0, 0], showsMotion: false)
            } else {
                let frame = clock.advance(to: timeline.date, toward: values)
                // The streams glide; the figures printed on them are the real ones straight away.
                FlowCanvas(values: frame.shown, labels: values, phases: frame.phases, showsMotion: true)
            }
        }
    }
}

/// Keeps each stream's light moving smoothly while its speed changes, and its width gliding to new values.
final class FlowClock {
    private var last: Date?
    private var phases = [0.0, 0.0, 0.0]
    private var shown: FlowValues?

    /// Trips along the stream per second. A trickle drifts, a heavy load moves briskly.
    static func speed(watts: Double) -> Double {
        0.12 + 0.45 * min(1, max(0, watts) / 60)
    }

    func advance(to date: Date, toward target: FlowValues) -> (shown: FlowValues, phases: [Double]) {
        let elapsed = min(0.1, max(0, last.map { date.timeIntervalSince($0) } ?? 0))
        last = date
        // The first frame starts at the real values: nothing grows in from zero when the panel opens.
        let from = shown ?? target
        let now = FlowValues(
            adapterToBattery: PowerFlow.eased(from.adapterToBattery, toward: target.adapterToBattery, elapsed: elapsed),
            adapterToMac: PowerFlow.eased(from.adapterToMac, toward: target.adapterToMac, elapsed: elapsed),
            batteryToMac: PowerFlow.eased(from.batteryToMac, toward: target.batteryToMac, elapsed: elapsed)
        )
        shown = now
        for (index, watts) in now.all.enumerated() {
            phases[index] = (phases[index] + elapsed * Self.speed(watts: watts)).truncatingRemainder(dividingBy: 1)
        }
        return (now, phases)
    }
}

/// One still frame of the diagram. Everything it draws comes from its inputs, so a frame can be checked.
struct FlowCanvas: View {
    var values: FlowValues
    /// The figures printed on the streams, when they differ from the sizes drawn because a stream is still gliding.
    var labels: FlowValues?
    var phases: [Double]
    var showsMotion: Bool

    var body: some View {
        Canvas { context, size in
            FlowRenderer(values: values, labels: labels ?? values, phases: phases, showsMotion: showsMotion).draw(&context, size: size)
        }
        .accessibilityElement()
        .accessibilityLabel("Power flow")
        .accessibilityValue((labels ?? values).spoken)
    }
}

struct FlowRenderer {
    var values: FlowValues
    var labels: FlowValues
    var phases: [Double]
    var showsMotion: Bool

    static let nodeWidth: CGFloat = 46
    static let nodeGap: CGFloat = 8
    static let ribbonInset: CGFloat = 9
    static let ribbonCorner: CGFloat = 4
    static let minimumNode: CGFloat = 44
    static let adapterColor = Color(red: 0.96, green: 0.68, blue: 0.18)
    static let batteryColor = Color(red: 0.25, green: 0.76, blue: 0.46)
    static let macColor = Color(red: 0.92, green: 0.27, blue: 0.33)
    static let temperatureColor = Color(red: 0.98, green: 0.52, blue: 0.14)

    /// How fully a stream is shown: it fades in over its first watt.
    private func presence(_ watts: Double) -> CGFloat {
        CGFloat(min(1, max(0, watts)))
    }

    func draw(_ context: inout GraphicsContext, size: CGSize) {
        let watts = values.all
        let shown = watts.map(presence)
        let adapterShown = max(shown[0], shown[1])
        let batterySourceShown = shown[2]
        let batterySinkShown = shown[0]
        let macShown = max(shown[1], shown[2])

        // Thickness is proportional to watts on a fixed scale. The sum is kept small enough that both
        // columns fit even when one node is at its minimum height.
        let available = max(40, size.height - Self.nodeGap - Self.minimumNode)
        let thickness = PowerFlow.streamThickness(watts: watts, available: Double(available)).map { CGFloat($0) }

        // Left column: adapter on top, battery as a source below. Right column: battery as a sink on top, Mac below.
        let adapterHeight = max(thickness[0] + thickness[1], Self.minimumNode * adapterShown)
        let batterySourceHeight = max(thickness[2], Self.minimumNode * batterySourceShown)
        let leftGap = Self.nodeGap * min(adapterShown, batterySourceShown)
        let leftTop = (size.height - adapterHeight - batterySourceHeight - leftGap) / 2
        let adapterBox = CGRect(x: 0, y: leftTop, width: Self.nodeWidth, height: adapterHeight)
        let batterySourceBox = CGRect(x: 0, y: adapterBox.maxY + leftGap, width: Self.nodeWidth, height: batterySourceHeight)

        let batterySinkHeight = max(thickness[0], Self.minimumNode * batterySinkShown)
        let macHeight = max(thickness[1] + thickness[2], Self.minimumNode * macShown)
        let rightGap = Self.nodeGap * min(batterySinkShown, macShown)
        let rightTop = (size.height - batterySinkHeight - macHeight - rightGap) / 2
        let rightX = size.width - Self.nodeWidth
        let batterySinkBox = CGRect(x: rightX, y: rightTop, width: Self.nodeWidth, height: batterySinkHeight)
        let macBox = CGRect(x: rightX, y: batterySinkBox.maxY + rightGap, width: Self.nodeWidth, height: macHeight)

        // Where each stream leaves its source and arrives at its sink, stacked and centred on the node.
        let adapterStart = adapterBox.midY - (thickness[0] + thickness[1]) / 2
        let macStart = macBox.midY - (thickness[1] + thickness[2]) / 2
        // A stream takes the colour of where the power is going: green into the battery, red into the Mac.
        let ribbons: [(from: CGFloat, to: CGFloat, color: Color)] = [
            (adapterStart, batterySinkBox.midY - thickness[0] / 2, Self.batteryColor),
            (adapterStart + thickness[0], macStart, Self.macColor),
            (batterySourceBox.midY - thickness[2] / 2, macStart + thickness[1], Self.macColor),
        ]
        let x0 = Self.nodeWidth + Self.ribbonInset
        let x1 = rightX - Self.ribbonInset

        for index in 0..<3 where shown[index] > 0.01 {
            let ribbon = ribbons[index]
            drawRibbon(
                &context, x0: x0, x1: x1, fromTop: ribbon.from, toTop: ribbon.to, thickness: thickness[index],
                color: ribbon.color, opacity: Double(shown[index]), phase: phases[index]
            )
            if shown[index] > 0.5 {
                let label = Text(BatteryText.watts(labels.all[index]))
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.primary)
                let centre = (ribbon.from + ribbon.to + thickness[index]) / 2
                // A thin stream cannot hold its label, so the label sits just outside it:
                // above the stream into the battery, below the streams into the Mac.
                let offset = thickness[index] / 2 + 9
                let y = thickness[index] >= 15 ? centre : (index == 0 ? centre - offset : centre + offset)
                context.draw(context.resolve(label), at: CGPoint(x: (x0 + x1) / 2, y: min(max(y, 8), size.height - 8)))
            }
        }

        // Totals beside a node are the real figures too, so they never trail the labels on the streams.
        drawNode(&context, box: adapterBox, symbol: "powerplug.fill", color: Self.adapterColor, shown: adapterShown,
                 total: shown[0] > 0.5 && shown[1] > 0.5 ? labels.all[0] + labels.all[1] : nil)
        drawNode(&context, box: batterySourceBox, symbol: "battery.75percent", color: Self.batteryColor, shown: batterySourceShown, total: nil)
        drawNode(&context, box: batterySinkBox, symbol: "battery.100percent.bolt", color: Self.batteryColor, shown: batterySinkShown, total: nil)
        drawNode(&context, box: macBox, symbol: "laptopcomputer", color: Self.macColor, shown: macShown,
                 total: shown[1] > 0.5 && shown[2] > 0.5 ? labels.all[1] + labels.all[2] : nil)
    }

    private func drawRibbon(
        _ context: inout GraphicsContext, x0: CGFloat, x1: CGFloat, fromTop: CGFloat, toTop: CGFloat,
        thickness: CGFloat, color: Color, opacity: Double, phase: Double
    ) {
        // The outline is drawn inset by the corner size and then stroked with round joins, which rounds the corners.
        let r = max(0.2, min(Self.ribbonCorner, thickness / 2 - 0.5))
        let bend = (x0 + x1) / 2
        var path = Path()
        path.move(to: CGPoint(x: x0 + r, y: fromTop + r))
        path.addCurve(to: CGPoint(x: x1 - r, y: toTop + r), control1: CGPoint(x: bend, y: fromTop + r), control2: CGPoint(x: bend, y: toTop + r))
        path.addLine(to: CGPoint(x: x1 - r, y: toTop + thickness - r))
        path.addCurve(
            to: CGPoint(x: x0 + r, y: fromTop + thickness - r),
            control1: CGPoint(x: bend, y: toTop + thickness - r), control2: CGPoint(x: bend, y: fromTop + thickness - r)
        )
        path.closeSubpath()
        let outline = path.strokedPath(StrokeStyle(lineWidth: r * 2, lineJoin: .round))

        context.drawLayer { layer in
            // The stream brightens toward its destination, which shows direction even with motion off.
            layer.opacity = opacity * 0.88
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [color.opacity(0.42), color]),
                startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)
            )
            layer.clip(to: path.union(outline))
            layer.fill(Path(CGRect(x: x0 - 1, y: min(fromTop, toTop) - 1, width: x1 - x0 + 2, height: abs(toTop - fromTop) + thickness + 2)), with: shading)
            guard showsMotion else { return }
            // Soft light drifts from source to destination.
            let bandWidth: CGFloat = 90
            let travel = x1 - x0 + bandWidth
            let top = min(fromTop, toTop)
            let height = max(fromTop, toTop) + thickness - top
            for band in 0..<2 {
                let position = (phase + Double(band) / 2).truncatingRemainder(dividingBy: 1)
                let centre = x0 - bandWidth / 2 + CGFloat(position) * travel
                let rect = CGRect(x: centre - bandWidth / 2, y: top, width: bandWidth, height: height)
                layer.fill(Path(rect), with: .linearGradient(
                    Gradient(colors: [.white.opacity(0), .white.opacity(0.22), .white.opacity(0)]),
                    startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)
                ))
            }
        }
    }

    private func drawNode(_ context: inout GraphicsContext, box: CGRect, symbol: String, color: Color, shown: CGFloat, total: Double?) {
        guard shown > 0.01, box.height > 1 else { return }
        context.drawLayer { layer in
            layer.opacity = Double(shown)
            layer.fill(Path(roundedRect: box, cornerRadius: 10), with: .color(Color.primary.opacity(0.09)))
            let icon = Text(Image(systemName: symbol)).font(.system(size: 16, weight: .medium)).foregroundStyle(color)
            let centre = CGPoint(x: box.midX, y: box.midY - (total == nil ? 0 : 7))
            layer.draw(layer.resolve(icon), at: centre)
            if let total {
                let label = Text(String(format: "%.0f W", total)).font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
                layer.draw(layer.resolve(label), at: CGPoint(x: box.midX, y: box.midY + 11))
            }
        }
    }
}
