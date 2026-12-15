import BatteryKit
import SwiftUI

/// The panel under the menu bar item: the limit, the charge, one sentence, and the flow.
struct PanelView: View {
    static let width: CGFloat = 340
    var model: BatteryModel
    var openDashboard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let reading = model.reading {
                HStack(spacing: 8) {
                    LimitMenu(model: model)
                    Spacer()
                    TopUpButton(model: model, reading: reading)
                    Button(action: openDashboard) {
                        Image(systemName: "rectangle.grid.2x2")
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("Open the dashboard")
                    .accessibilityLabel("Open the dashboard")
                }
                ChargeBar(reading: reading, limit: model.limit)
                Text(BatteryText.statusSentence(reading, limit: model.limit, toppingUp: model.toppingUp))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LiveFlow(values: FlowValues(PowerFlow(reading)), active: model.panelVisible)
                    .frame(height: 150)
                if let message = model.limitMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(footnote(reading))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                Text("No battery found").font(.headline)
                Text("This Mac did not report a battery.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }

    private func footnote(_ reading: BatteryReading) -> String {
        var parts: [String] = []
        // Only the steady macOS figure goes here. The measured one wobbles by a point or two.
        if let health = model.macOSHealth { parts.append("\(health)% health") }
        parts.append("\(reading.cycleCount) cycles")
        if let temperature = reading.temperatureC { parts.append(String(format: "%.1f °C", temperature)) }
        return parts.joined(separator: "  ·  ")
    }
}

// MARK: - Shared controls

struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Color.primary.opacity(configuration.isPressed ? 0.18 : 0.09), in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Shows the limit and lets you pick another from what macOS offers.
struct LimitMenu: View {
    var model: BatteryModel

    var body: some View {
        if let limit = model.limit, limit.supported {
            Menu {
                ForEach(limit.options, id: \.self) { option in
                    Button {
                        model.setLimit(option)
                    } label: {
                        if option == limit.limit {
                            Label(Self.name(option), systemImage: "checkmark")
                        } else {
                            Text(Self.name(option))
                        }
                    }
                }
            } label: {
                (Text("Limit  ").fontWeight(.semibold) + Text(limit.isLimited ? "\(limit.limit)%" : "Off"))
                    .font(.callout)
                    .monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Color.primary.opacity(0.09), in: Capsule())
            .disabled(model.limitBusy)
            .accessibilityLabel("Charge limit")
            .accessibilityValue(limit.isLimited ? "\(limit.limit) percent" : "Off")
        } else {
            Text(model.limit == nil ? "Checking the limit" : "No limit on this Mac")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    static func name(_ option: Int) -> String {
        option >= 100 ? "No limit" : "\(option)%"
    }
}

/// Charges to 100% once. It needs a limit to lift and the adapter to charge from.
struct TopUpButton: View {
    var model: BatteryModel
    var reading: BatteryReading

    var body: some View {
        if model.toppingUp {
            Button {
                model.stopTopUp()
            } label: {
                Label("Stop top up", systemImage: "xmark.circle")
            }
            .buttonStyle(PillButtonStyle())
            .help("Go back to your \(model.state.topUp.previousLimit)% limit now")
        } else {
            Button {
                model.startTopUp()
            } label: {
                Label("Top Up", systemImage: "plus.circle")
            }
            .buttonStyle(PillButtonStyle())
            .disabled(!(model.limit?.isLimited ?? false) || model.limitBusy)
            .help(model.limit?.isLimited == true
                ? (reading.externalConnected
                    ? "Charge to 100% once. Your limit returns when you unplug."
                    : "Charge to 100% the next time you plug in. Your limit returns when you unplug after that.")
                : "Top Up lifts a charge limit for one charge. No limit is set.")
        }
    }
}

/// Charge level as a bar, with the percentage inside and a tick where the limit sits.
struct ChargeBar: View {
    var reading: BatteryReading
    var limit: ChargeLimitState?
    var height: CGFloat = 24

    private var tint: Color {
        switch reading.state {
        // Green whenever the Mac is on the adapter. Red is the Mac's colour in the flow, and a red charge
        // bar would read as a warning.
        case .charging, .full, .pluggedNotCharging: return FlowRenderer.batteryColor
        case .onBattery: return Color.primary.opacity(0.55)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let fill = max(height, width * CGFloat(min(max(reading.percent, 0), 100)) / 100)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 3).fill(Color.primary.opacity(0.09))
                RoundedRectangle(cornerRadius: height / 3).fill(tint.opacity(0.85)).frame(width: fill)
                HStack(spacing: 6) {
                    Text("\(reading.percent)%")
                        .font(.system(size: height * 0.54, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if reading.state == .charging {
                        Image(systemName: "bolt.fill").font(.system(size: height * 0.42))
                    } else if reading.externalConnected {
                        Image(systemName: "powerplug.fill").font(.system(size: height * 0.42))
                    }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                .padding(.leading, 9)
                if let limit, limit.isLimited {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.primary)
                        .frame(width: 3, height: height + 8)
                        .offset(x: width * CGFloat(limit.limit) / 100 - 1.5)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Charge level")
        .accessibilityValue(limit?.isLimited == true ? "\(reading.percent) percent, limit \(limit!.limit) percent" : "\(reading.percent) percent")
    }
}
