import HeaterKit
import HeaterProtocol
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    let store: HeaterStore

    @State private var confirmingStart = false
    @State private var showingSettings = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionBanner(store: store)
                if let failure = store.lastFailure {
                    Banner(text: Wording.failure(failure), systemImage: "exclamationmark.bubble",
                           tint: .orange, dismiss: { store.dismissFailure() })
                }
                if let status = store.status {
                    if status.hasFault { faultBanner(status) }
                    stateCard(status)
                    readings(status)
                    controls(status)
                } else {
                    noStatusCard
                }
            }
            .padding()
        }
        .navigationTitle(model.heaterName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Settings", systemImage: "gearshape") { showingSettings = true }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(store: store)
        }
        .confirmationDialog("Start the heater?", isPresented: $confirmingStart, titleVisibility: .visible) {
            Button("Start heater") { send { try await store.setPower(true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Check the exhaust is clear and the space is ventilated.")
        }
    }

    // MARK: - Sections

    private func faultBanner(_ status: HeaterStatus) -> some View {
        Banner(text: "The heater reports fault \(Wording.faultCode(status.errorCode)). The meaning of this code has not been confirmed for this heater yet; check the heater's display and manual.",
               systemImage: "exclamationmark.triangle.fill", tint: .red)
    }

    private func stateCard(_ status: HeaterStatus) -> some View {
        VStack(spacing: 6) {
            Text(Wording.step(status.step))
                .font(.largeTitle.bold())
            Text(targetSummary(status))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var noStatusCard: some View {
        VStack(spacing: 8) {
            Text("No live status")
                .font(.title2.bold())
            if let last = store.lastKnown {
                Text("Last report at \(last.date.formatted(date: .omitted, time: .standard)): \(Wording.step(last.status.step)). It may have changed since.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            } else {
                Text("The heater has not reported its state yet.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func readings(_ status: HeaterStatus) -> some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Reading(title: "Cabin", value: Wording.temperature(status.cabinTemperature, fahrenheit: model.usesFahrenheit))
                Reading(title: "Heater body", value: Wording.temperature(Double(status.caseTemperature), fahrenheit: model.usesFahrenheit))
            }
            GridRow {
                Reading(title: "Supply", value: Wording.voltage(status.supplyVoltage))
                Reading(title: "Altitude", value: "\(status.altitude) m")
            }
        }
    }

    @ViewBuilder
    private func controls(_ status: HeaterStatus) -> some View {
        let busy = store.activeCommand != nil

        VStack(spacing: 16) {
            Picker("Mode", selection: Binding(
                get: { status.mode.controlMode },
                set: { mode in
                    if let mode { send { try await store.setMode(mode) } }
                })) {
                Text("Power level").tag(ControlMode?.some(.level))
                Text("Thermostat").tag(ControlMode?.some(.thermostat))
            }
            .pickerStyle(.segmented)

            if let mode = status.mode.controlMode {
                targetStepper(status, mode: mode)
            }

            if status.isOn {
                Button {
                    send { try await store.setPower(false) }
                } label: {
                    powerLabel("Stop heater", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                Button {
                    confirmingStart = true
                } label: {
                    powerLabel("Start heater", systemImage: "flame.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(status.hasFault)
            }
        }
        .disabled(busy)
        .overlay(alignment: .top) {
            if busy { ProgressView().offset(y: -12) }
        }
    }

    private func targetStepper(_ status: HeaterStatus, mode: ControlMode) -> some View {
        let value = mode == .level ? status.level : status.targetTemperature ?? Limits.temperatureCelsius.lowerBound
        let range = mode == .level ? Limits.level : Limits.temperatureCelsius
        let text = mode == .level
            ? "Level \(value)"
            : Wording.temperature(Double(value), fahrenheit: model.usesFahrenheit)

        return HStack {
            stepButton("minus", label: "Decrease", enabled: value > range.lowerBound) {
                try await store.setTarget(value - 1)
            }
            Spacer()
            VStack {
                Text(text).font(.title.bold().monospacedDigit())
                Text(mode == .level ? "Power level" : "Target temperature")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            stepButton("plus", label: "Increase", enabled: value < range.upperBound) {
                try await store.setTarget(value + 1)
            }
        }
    }

    private func stepButton(_ systemImage: String, label: String, enabled: Bool,
                            action: @escaping @MainActor () async throws -> Void) -> some View {
        Button {
            send(action)
        } label: {
            Image(systemName: systemImage)
                .font(.title2.bold())
                .frame(width: 64, height: 64)
        }
        .buttonStyle(.bordered)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func powerLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.title3.bold())
            .frame(maxWidth: .infinity, minHeight: 56)
    }

    private func targetSummary(_ status: HeaterStatus) -> String {
        switch status.mode {
        case .level:
            "Power level \(status.level)"
        case .thermostat:
            "Thermostat" + (status.targetTemperature.map {
                ", target " + Wording.temperature(Double($0), fahrenheit: model.usesFahrenheit)
            } ?? "")
        case .none, .unknown:
            status.isOn ? "On" : "Idle"
        }
    }

    /// Runs a command. Failures are recorded by the store and shown as a banner.
    private func send(_ action: @escaping @MainActor () async throws -> Void) {
        Task { try? await action() }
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

struct Banner: View {
    let text: String
    let systemImage: String
    let tint: Color
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage).foregroundStyle(tint)
            Text(text).font(.callout)
            Spacer(minLength: 0)
            if let dismiss {
                Button("Dismiss", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ConnectionBanner: View {
    let store: HeaterStore

    var body: some View {
        switch store.connection {
        case .connected:
            EmptyView()
        case .connecting:
            progress("Connecting…")
        case .reconnecting(let attempt):
            progress("Not connected. Trying again (attempt \(attempt))…"
                     + (store.lastConnectionError.map { " " + Wording.transportError($0) } ?? ""))
        case .failed(let error):
            VStack(alignment: .leading, spacing: 8) {
                Banner(text: Wording.transportError(error), systemImage: "wifi.slash", tint: .red)
                Button("Try again") { store.connect() }.buttonStyle(.bordered)
            }
        case .disconnected:
            Button("Connect") { store.connect() }.buttonStyle(.bordered)
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).font(.callout)
            Spacer(minLength: 0)
        }
        .padding()
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}
