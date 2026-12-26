import HeaterKit
import HeaterProtocol
import SwiftUI

/// Fault banner, run state and readings for one status report. Shared by the
/// direct and remote dashboards.
struct StatusPanel: View {
    let status: HeaterStatus
    let usesFahrenheit: Bool

    var body: some View {
        VStack(spacing: 16) {
            if status.hasFault {
                Banner(text: "The heater reports fault \(Wording.faultCode(status.errorCode)). The meaning of this code has not been confirmed for this heater yet; check the heater's display and manual.",
                       systemImage: "exclamationmark.triangle.fill", tint: .red)
            }

            VStack(spacing: 6) {
                Text(Wording.step(status.step))
                    .font(.largeTitle.bold())
                Text(summary)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .combine)

            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Reading(title: "Cabin", value: Wording.temperature(status.cabinTemperature, fahrenheit: usesFahrenheit))
                    Reading(title: "Heater body", value: Wording.temperature(Double(status.caseTemperature), fahrenheit: usesFahrenheit))
                }
                GridRow {
                    Reading(title: "Supply", value: Wording.voltage(status.supplyVoltage))
                    Reading(title: "Altitude", value: "\(status.altitude) m")
                }
            }
        }
    }

    private var summary: String {
        switch status.mode {
        case .level:
            "Power level \(status.level)"
        case .thermostat:
            "Thermostat" + (status.targetTemperature.map {
                ", target " + Wording.temperature(Double($0), fahrenheit: usesFahrenheit)
            } ?? "")
        case .none, .unknown:
            status.isOn ? "On" : "Idle"
        }
    }
}

/// Shown in place of `StatusPanel` when there is nothing current to show.
struct NoStatusCard: View {
    /// The most recent report, however old, and when it was made.
    let last: (status: HeaterStatus, date: Date)?
    var title = "No live status"
    var explanation = "The heater has not reported its state yet."

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.title2.bold())
            if let last {
                Text("Last report at \(last.date.formatted(date: .omitted, time: .standard)): \(Wording.step(last.status.step)). It may have changed since.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            } else {
                Text(explanation)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Minus and plus buttons around the current level or target temperature.
/// Shows nothing if the heater has not reported a mode a target applies to.
struct TargetStepper: View {
    let status: HeaterStatus
    let usesFahrenheit: Bool
    let onChange: (Int) -> Void

    var body: some View {
        if let mode = status.mode.controlMode {
            let value = mode == .level ? status.level : status.targetTemperature ?? Limits.temperatureCelsius.lowerBound
            let range = mode == .level ? Limits.level : Limits.temperatureCelsius

            HStack {
                button("minus", label: "Decrease", enabled: value > range.lowerBound) { onChange(value - 1) }
                Spacer()
                VStack {
                    Text(mode == .level ? "Level \(value)" : Wording.temperature(Double(value), fahrenheit: usesFahrenheit))
                        .font(.title.bold().monospacedDigit())
                    Text(mode == .level ? "Power level" : "Target temperature")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Spacer()
                button("plus", label: "Increase", enabled: value < range.upperBound) { onChange(value + 1) }
            }
        }
    }

    private func button(_ systemImage: String, label: String, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.bold())
                .frame(width: 64, height: 64)
        }
        .buttonStyle(.bordered)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct PowerLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.title3.bold())
            .frame(maxWidth: .infinity, minHeight: 56)
    }
}

private struct Reading: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Reminder on the phone at the heater that it is acting as the bridge.
struct SharingBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let warning = model.bridge?.activeWarning {
            Banner(text: "Warning sent to the other phone. " + Wording.warning(warning),
                   systemImage: "bell.badge.fill", tint: .red)
        }
        switch model.bridge?.state {
        case .failing(let reason):
            Banner(text: "Sharing is not working. \(reason)", systemImage: "antenna.radiowaves.left.and.right.slash", tint: .orange)
        case .running:
            Banner(text: "Sharing this heater. Keep this phone plugged in with the app open, or the other phone loses contact.",
                   systemImage: "antenna.radiowaves.left.and.right", tint: .green)
        case .starting:
            Banner(text: "Contacting the relay…", systemImage: "antenna.radiowaves.left.and.right", tint: .gray)
        case .stopped, nil:
            EmptyView()
        }
    }
}
