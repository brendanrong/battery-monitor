import AppKit
import BatteryKit
import Charts
import SwiftUI

/// The app's window: an overview, schedules and settings.
struct DashboardView: View {
    enum Page: String, CaseIterable, Identifiable {
        case overview = "Dashboard"
        case schedule = "Schedule"
        case settings = "Settings"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .overview: return "rectangle.grid.2x2"
            case .schedule: return "calendar.badge.clock"
            case .settings: return "gearshape"
            }
        }
    }

    var model: BatteryModel
    @State var page: Page = .overview

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch page {
                case .overview: OverviewPage(model: model)
                case .schedule: SchedulePage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 760, minHeight: 560)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Page.allCases) { item in
                Button {
                    page = item
                } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(page == item ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            Spacer()
            Text("Battery Monitor")
                .font(.caption.weight(.semibold))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .padding(.top, 6)
        }
        .padding(12)
        .frame(width: 176)
    }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ValueRow: View {
    var label: String
    var value: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// One line chart of the last 24 hours. Samples more than five minutes apart are not joined, so gaps stay gaps.
private struct HistoryChart: View {
    var samples: [HistorySample]
    var value: (HistorySample) -> Double?
    var unit: String
    var color: Color
    var domain: ClosedRange<Double>?
    var limit: Double?
    /// Scale the axis to the data, for values like temperature that never come near zero.
    var fit = false

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let value: Double
        let segment: Int
    }

    private var points: [Point] {
        var segment = 0
        var previous: Double?
        var result: [Point] = []
        for (index, sample) in samples.enumerated() {
            guard let y = value(sample) else { continue }
            if let previous, sample.t - previous > 300 { segment += 1 }
            previous = sample.t
            result.append(Point(id: index, date: sample.date, value: y, segment: segment))
        }
        return result
    }

    private func fitted(_ points: [Point]) -> ClosedRange<Double>? {
        guard fit, let low = points.map(\.value).min(), let high = points.map(\.value).max() else { return nil }
        return (low - 2).rounded(.down)...(high + 2).rounded(.up)
    }

    var body: some View {
        let points = points
        if points.count < 2 {
            Text("Fills in as the app runs. One reading is saved each minute.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        } else {
            let end = Date()
            let chart = Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.date), y: .value(unit, point.value), series: .value("Run", point.segment))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(color)
                }
                if let limit {
                    RuleMark(y: .value("Limit", limit))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(Color.secondary)
                }
            }
            .chartXScale(domain: end.addingTimeInterval(-24 * 3600)...end)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        if let number = mark.as(Double.self) { Text("\(Int(number))\(unit)") }
                    }
                }
            }
            .chartXAxis {
                // The aligned preset keeps the first and last labels inside the chart instead of clipping them.
                AxisMarks(preset: .aligned, values: .stride(by: .hour, count: 6)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour())
                }
            }
            .padding(.trailing, 4)
            .frame(height: 96)
            if let domain = domain ?? fitted(points) {
                chart.chartYScale(domain: domain)
            } else {
                chart
            }
        }
    }
}

// MARK: - Overview

private struct OverviewPage: View {
    var model: BatteryModel

    var body: some View {
        ScrollView {
            if let reading = model.reading {
                VStack(spacing: 14) {
                    header(reading)
                    flowCard(reading)
                    // Two plain columns, so cards of different heights stack without gaps.
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 14) {
                            Card(title: "Battery level") {
                                HistoryChart(samples: model.samples, value: { Double($0.pct) }, unit: "%",
                                             color: FlowRenderer.batteryColor, domain: 0...100,
                                             limit: model.limit?.isLimited == true ? Double(model.limit!.limit) : nil)
                            }
                            Card(title: "Battery temperature") {
                                HistoryChart(samples: model.samples, value: { $0.tempC }, unit: "°", color: FlowRenderer.temperatureColor, fit: true)
                            }
                            energy
                        }
                        VStack(spacing: 14) {
                            Card(title: "Battery power") {
                                HistoryChart(samples: model.samples, value: { $0.watts }, unit: " W", color: FlowRenderer.adapterColor)
                            }
                            specifications(reading)
                            KeepAwakeCard(model: model)
                        }
                    }
                }
                .padding(18)
            } else {
                Text("This Mac did not report a battery.")
                    .foregroundStyle(.secondary)
                    .padding(18)
            }
        }
    }

    private func header(_ reading: BatteryReading) -> some View {
        Card(title: BatteryText.stateName(reading.state)) {
            HStack(spacing: 10) {
                LimitMenu(model: model)
                TopUpButton(model: model, reading: reading)
                Spacer()
            }
            ChargeBar(reading: reading, limit: model.limit, height: 30)
            Text(BatteryText.statusSentence(reading, limit: model.limit, toppingUp: model.toppingUp))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = model.limitMessage {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func flowCard(_ reading: BatteryReading) -> some View {
        let flow = PowerFlow(reading)
        let values = FlowValues(flow)
        return Card(title: "Power flow") {
            HStack(spacing: 18) {
                strip("Adapter", reading.externalConnected ? BatteryText.watts(flow.adapterW) : "Unplugged", FlowRenderer.adapterColor)
                strip("MacBook", BatteryText.watts(flow.macW), FlowRenderer.macColor)
                strip("Battery", BatteryText.watts(flow.batteryW, signed: true), FlowRenderer.batteryColor)
                Spacer()
                if let watts = reading.adapterWatts {
                    Text("\(watts) W charger").font(.caption).foregroundStyle(.secondary)
                }
            }
            LiveFlow(values: values, active: model.dashboardVisible)
                .frame(height: 160)
        }
    }

    private func strip(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func specifications(_ reading: BatteryReading) -> some View {
        Card(title: "Specifications") {
            if let health = model.macOSHealth {
                ValueRow(label: "Health", value: "\(health)%", note: "as macOS reports it")
            }
            ValueRow(label: "Maximum capacity", value: "\(BatteryText.milliampHours(reading.maxCapacityMAh)) mAh",
                     note: "\(reading.measuredCapacityPercent)% now")
            ValueRow(label: "Design capacity", value: "\(BatteryText.milliampHours(reading.designCapacityMAh)) mAh")
            if let hardware = reading.hardwarePercent {
                ValueRow(label: "Hardware charge", value: "\(hardware)%", note: "macOS shows \(reading.percent)%")
            }
            ValueRow(label: "Cycles", value: "\(reading.cycleCount)",
                     note: reading.designCycleCount.map { "of \(BatteryText.milliampHours($0))" })
            ValueRow(label: "Temperature", value: reading.temperatureC.map { String(format: "%.1f °C", $0) } ?? "Not reported")
            ValueRow(label: "Voltage", value: String(format: "%.2f V", Double(reading.voltageMV) / 1000))
        }
    }

    private var energy: some View {
        Card(title: "Using the most power") {
            if model.apps.isEmpty {
                Text("Nothing is using much power right now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.apps) { app in
                    HStack {
                        Text(app.name).lineLimit(1)
                        Spacer()
                        Text(BatteryText.watts(app.watts)).fontWeight(.medium).monospacedDigit()
                        if let running = NSWorkspace.shared.runningApplications.first(where: {
                            $0.activationPolicy == .regular && $0.localizedName == app.name
                        }) {
                            Button("Quit") { running.terminate() }
                                .controlSize(.small)
                                .accessibilityLabel("Quit \(app.name)")
                        }
                    }
                    .font(.callout)
                }
            }
            Text("Measured over the last 5 seconds, from the processor work each app causes.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct KeepAwakeCard: View {
    var model: BatteryModel

    var body: some View {
        Card(title: "Keep awake") {
            if let session = model.keepAwake {
                Text(session.endsAt.map { "Your Mac will stay awake until \($0.formatted(date: .omitted, time: .shortened))." }
                    ?? "Your Mac will stay awake until you stop it.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Stop") { model.stopKeepAwake() }
            } else {
                Text("Stops your Mac from going to sleep on its own, for a download or a long task.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button("30 min") { model.startKeepAwake(minutes: 30) }
                    Button("1 hour") { model.startKeepAwake(minutes: 60) }
                    Button("3 hours") { model.startKeepAwake(minutes: 180) }
                    Button("Until I stop") { model.startKeepAwake(minutes: nil) }
                }
                .controlSize(.small)
            }
            if let message = model.keepAwakeMessage {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Schedule

private struct SchedulePage: View {
    var model: BatteryModel
    @State private var isTopUp = false
    @State private var limitValue = 80
    @State private var repeatKind = 0
    @State private var days: Set<Int> = [2]
    @State private var time = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()

    private let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card(title: "Tasks") {
                    if model.state.tasks.isEmpty {
                        Text("No tasks yet. Add one below, for example a top up before a travel day.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.state.tasks) { task in
                        HStack(alignment: .firstTextBaseline) {
                            Toggle(isOn: Binding(get: { task.enabled }, set: { model.setTask(task.id, enabled: $0) })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.summary).font(.callout)
                                    Text(next(task)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .toggleStyle(.checkbox)
                            Spacer()
                            Button("Remove") { model.removeTask(task.id) }
                                .controlSize(.small)
                        }
                    }
                }
                Card(title: "Add a task") {
                    Picker("Action", selection: $isTopUp) {
                        Text("Set the charge limit").tag(false)
                        Text("Top up to 100%").tag(true)
                    }
                    if !isTopUp {
                        Picker("Limit", selection: $limitValue) {
                            ForEach(model.limit?.options ?? [80, 85, 90, 95, 100], id: \.self) { option in
                                Text(LimitMenu.name(option)).tag(option)
                            }
                        }
                    }
                    Picker("Repeat", selection: $repeatKind) {
                        Text("Every day").tag(0)
                        Text("Weekdays").tag(1)
                        Text("Chosen days").tag(2)
                    }
                    if repeatKind == 2 {
                        HStack(spacing: 4) {
                            ForEach(1...7, id: \.self) { day in
                                Toggle(dayNames[day - 1], isOn: Binding(
                                    get: { days.contains(day) },
                                    set: { on in if on { days.insert(day) } else { days.remove(day) } }
                                ))
                                .toggleStyle(.button)
                                .controlSize(.small)
                            }
                        }
                    }
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    Button("Add task") { add() }
                        .disabled(repeatKind == 2 && days.isEmpty)
                    Text("Tasks run while the Mac is awake. One missed during sleep runs when the Mac wakes, if that is within a day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 420, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !model.state.runs.isEmpty {
                    Card(title: "History") {
                        ForEach(model.state.runs.prefix(10)) { run in
                            HStack(alignment: .firstTextBaseline) {
                                Text(run.at.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                                Text(run.taskSummary).lineLimit(1)
                                Spacer()
                                Text(run.outcome).foregroundStyle(.secondary)
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private func next(_ task: ScheduledTask) -> String {
        guard task.enabled else { return "Off" }
        guard let date = ScheduleEngine.nextOccurrence(of: task, after: Date(), calendar: .current) else { return "Never runs" }
        return "Next: \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    private func add() {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let repeats: ScheduledTask.Repeat = repeatKind == 0 ? .daily : repeatKind == 1 ? .weekdays : .weekly(days)
        model.addTask(ScheduledTask(
            action: isTopUp ? .topUp : .setLimit(limitValue), repeats: repeats,
            hour: parts.hour ?? 8, minute: parts.minute ?? 0, createdAt: Date()
        ))
    }
}

// MARK: - Settings

private struct SettingsPage: View {
    var model: BatteryModel

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card(title: "General") {
                    if LoginItem.available {
                        Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                        if let message = model.launchAtLoginMessage {
                            Text(message).font(.caption).foregroundStyle(.red)
                        }
                    }
                    Text("Hold Command and drag the menu bar item to move it. macOS remembers where you put it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Card(title: "Menu bar") {
                    Toggle("Show the percentage", isOn: model.binding(\.menuBarShowsPercent))
                    Toggle("Show battery power", isOn: model.binding(\.menuBarShowsPower))
                    Toggle("Show battery temperature", isOn: model.binding(\.menuBarShowsTemperature))
                }
                Card(title: "Charge limit") {
                    Text("This app sets the limit built into macOS. macOS holds it in firmware, so it also holds while the Mac sleeps or this app is closed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("When the charge is above the limit, macOS runs the Mac from the battery until it comes down. macOS offers 80 to 100% on this Mac. Limits below 80%, calibration and pausing for heat are not possible here, because macOS 27 keeps those controls to itself.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Card(title: "Alerts") {
                    alertRow(title: "At \(model.settings.alerts.chargeThreshold)% while plugged in",
                             isOn: model.binding(\.alerts.chargeAlertEnabled),
                             value: model.binding(\.alerts.chargeThreshold), range: 50...100, step: 5)
                    alertRow(title: "Above \(Int(model.settings.alerts.temperatureThresholdC)) °C",
                             isOn: model.binding(\.alerts.temperatureAlertEnabled),
                             value: Binding(
                                get: { Int(model.settings.alerts.temperatureThresholdC) },
                                set: { model.binding(\.alerts.temperatureThresholdC).wrappedValue = Double($0) }
                             ), range: 30...50, step: 1)
                }
                Card(title: "Keep awake") {
                    Stepper("Let the Mac sleep again at \(model.settings.keepAwake.stopBelowPercent)% battery",
                            value: model.binding(\.keepAwake.stopBelowPercent), in: 5...95, step: 5)
                    Toggle("End keep awake when unplugged", isOn: model.binding(\.keepAwake.stopWhenUnplugged))
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
    }

    private func alertRow(title: String, isOn: Binding<Bool>, value: Binding<Int>, range: ClosedRange<Int>, step: Int) -> some View {
        HStack {
            Toggle(title, isOn: isOn)
            Spacer()
            Stepper("Threshold", value: value, in: range, step: step)
                .labelsHidden()
                .disabled(!isOn.wrappedValue)
        }
    }
}
