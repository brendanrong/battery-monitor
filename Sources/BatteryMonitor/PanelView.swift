import BatteryKit
import Charts
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 340
    var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reading = model.reading {
                header(reading)
                PowerFlow(reading: reading)
                Divider()
                details(reading)
                Divider()
                limitSection
                Divider()
                HistoryChart(samples: model.samples, limit: model.limit)
                Divider()
                alertsSection
            } else {
                Text("No battery found")
                    .font(.headline)
                Text("This Mac did not report a battery.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Divider()
            footer
        }
        .padding(16)
    }

    // MARK: Header

    private func header(_ reading: BatteryReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(reading.percent)%")
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(BatteryText.stateName(reading.state))
                        .font(.headline)
                    Text(BatteryText.detailLine(reading, limit: model.limit))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            ChargeBar(percent: reading.percent, limit: model.limit?.isLimited == true ? model.limit?.limit : nil, tint: tint(reading.state))
        }
    }

    private func tint(_ state: PowerState) -> Color {
        switch state {
        case .charging, .full: return .green
        case .pluggedNotCharging: return .blue
        case .onBattery: return .primary.opacity(0.75)
        }
    }

    // MARK: Details

    private func details(_ reading: BatteryReading) -> some View {
        VStack(spacing: 7) {
            DetailRow(
                label: "Health", value: "\(reading.healthPercent)%",
                note: "\(BatteryText.milliampHours(reading.maxCapacityMAh)) of \(BatteryText.milliampHours(reading.designCapacityMAh)) mAh"
            )
            DetailRow(
                label: "Cycles", value: "\(reading.cycleCount)",
                note: reading.designCycleCount.map { "of \(BatteryText.milliampHours($0))" }
            )
            DetailRow(
                label: "Temperature",
                value: reading.temperatureC.map { String(format: "%.1f °C", $0) } ?? "Not reported",
                note: nil
            )
            DetailRow(label: "Voltage", value: String(format: "%.2f V", Double(reading.voltageMV) / 1000), note: nil)
        }
    }

    // MARK: Charge limit

    @ViewBuilder private var limitSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Charge limit")
                .font(.subheadline.weight(.semibold))
            if let limit = model.limit, limit.supported {
                HStack(spacing: 6) {
                    ForEach(limit.options, id: \.self) { option in
                        LimitChip(option: option, selected: option == limit.limit) {
                            model.setLimit(option)
                        }
                    }
                }
                .disabled(model.limitBusy)
                .opacity(model.limitBusy ? 0.6 : 1)
                Text(limit.isLimited
                    ? "macOS stops charging at \(limit.limit)% and holds it there, asleep or awake."
                    : "No limit. The battery charges to 100%.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.limit != nil {
                Text("This Mac does not offer a charge limit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Checking what macOS offers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let message = model.limitMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Alerts

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Alerts")
                .font(.subheadline.weight(.semibold))
            AlertRow(
                title: "At \(model.settings.chargeThreshold)% while plugged in",
                isOn: model.binding(\.chargeAlertEnabled),
                value: model.binding(\.chargeThreshold),
                range: 50...100, step: 5
            )
            AlertRow(
                title: "Above \(Int(model.settings.temperatureThresholdC)) °C",
                isOn: model.binding(\.temperatureAlertEnabled),
                value: Binding(
                    get: { Int(model.settings.temperatureThresholdC) },
                    set: { model.binding(\.temperatureThresholdC).wrappedValue = Double($0) }
                ),
                range: 30...50, step: 1
            )
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if LoginItem.available {
                    Toggle("Open at login", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.callout)
                }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            if let message = model.launchAtLoginMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Pieces

/// Charge level as a bar, with a tick where the charge limit sits.
private struct ChargeBar: View {
    let percent: Int
    let limit: Int?
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(tint)
                    .frame(width: max(6, width * CGFloat(min(max(percent, 0), 100)) / 100))
                if let limit {
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: 2, height: 12)
                        .offset(x: width * CGFloat(limit) / 100 - 1)
                }
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Charge level")
        .accessibilityValue(limit.map { "\(percent) percent, limit \($0) percent" } ?? "\(percent) percent")
    }
}

/// Where the power is going right now: in from the adapter, out to the system, in or out of the battery.
private struct PowerFlow: View {
    let reading: BatteryReading

    var body: some View {
        HStack(spacing: 8) {
            tile(
                title: "From adapter",
                value: reading.externalConnected ? BatteryText.watts(Double(reading.systemPowerInMW ?? 0) / 1000) : "Unplugged",
                note: reading.adapterWatts.map { "\($0) W charger" }
            )
            tile(
                title: "System",
                value: reading.systemLoadMW.map { BatteryText.watts(Double($0) / 1000) } ?? "Not reported",
                note: nil
            )
            tile(
                title: "Battery",
                value: BatteryText.watts(reading.batteryPowerW, signed: true),
                note: reading.batteryPowerW > 0.05 ? "Charging" : reading.batteryPowerW < -0.05 ? "Draining" : "Idle"
            )
        }
    }

    private func tile(title: String, value: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(note ?? " ")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

private struct DetailRow: View {
    let label: String
    let value: String
    let note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

private struct LimitChip: View {
    let option: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(option >= 100 ? "Off" : "\(option)%")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.primary.opacity(0.85) : Color.primary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .foregroundStyle(selected ? Color(nsColor: .windowBackgroundColor) : Color.primary)
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option >= 100 ? "No charge limit" : "Limit charge to \(option) percent")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AlertRow: View {
    let title: String
    @Binding var isOn: Bool
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        HStack {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.checkbox)
            Spacer()
            Stepper("Threshold", value: $value, in: range, step: step)
                .labelsHidden()
                .disabled(!isOn)
        }
        .font(.callout)
    }
}

/// Charge and battery power over the last 24 hours.
private struct HistoryChart: View {
    let samples: [HistorySample]
    let limit: ChargeLimitState?

    /// Both charts reserve the same label width so their time axes line up.
    private static let axisLabelWidth: CGFloat = 42

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let percent: Int
        let watts: Double
        /// Samples more than five minutes apart belong to separate lines, so gaps stay gaps.
        let segment: Int
    }

    private var points: [Point] {
        var segment = 0
        var previous: Double?
        return samples.enumerated().map { index, sample in
            if let previous, sample.t - previous > 300 { segment += 1 }
            previous = sample.t
            return Point(id: index, date: sample.date, percent: sample.pct, watts: sample.watts, segment: segment)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Last 24 hours")
                .font(.subheadline.weight(.semibold))
            if samples.count < 2 {
                Text("The chart fills in as the app runs. It saves one reading a minute.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let points = points
                let end = Date()
                let start = end.addingTimeInterval(-24 * 3600)
                chartLabel("Charge")
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("Time", point.date),
                            y: .value("Charge", point.percent),
                            series: .value("Run", point.segment)
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.green)
                    }
                    if let limit, limit.isLimited {
                        RuleMark(y: .value("Limit", limit.limit))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(Color.secondary)
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel { if let v = value.as(Int.self) { Text("\(v)%").frame(width: Self.axisLabelWidth, alignment: .leading) } }
                    }
                }
                .chartXAxis(.hidden)
                .frame(height: 64)

                chartLabel("Battery power")
                Chart(points) { point in
                    BarMark(
                        x: .value("Time", point.date),
                        y: .value("Watts", point.watts),
                        width: .fixed(1.5)
                    )
                    .foregroundStyle(point.watts >= 0 ? Color.green : Color.orange)
                }
                .chartXScale(domain: start...end)
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v)) W").frame(width: Self.axisLabelWidth, alignment: .leading) } }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .frame(height: 64)
            }
        }
    }

    private func chartLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
