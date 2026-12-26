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
                if model.bridge != nil { SharingBanner() }
                if let status = store.status {
                    StatusPanel(status: status, usesFahrenheit: model.usesFahrenheit)
                    controls(status)
                } else {
                    NoStatusCard(last: store.lastKnown.map { ($0.status, $0.date) })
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

            TargetStepper(status: status, usesFahrenheit: model.usesFahrenheit) { value in
                send { try await store.setTarget(value) }
            }

            if status.isOn {
                Button {
                    send { try await store.setPower(false) }
                } label: {
                    PowerLabel(title: "Stop heater", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                Button {
                    confirmingStart = true
                } label: {
                    PowerLabel(title: "Start heater", systemImage: "flame.fill")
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

    /// Runs a command. Failures are recorded by the store and shown as a banner.
    private func send(_ action: @escaping @MainActor () async throws -> Void) {
        Task { try? await action() }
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
