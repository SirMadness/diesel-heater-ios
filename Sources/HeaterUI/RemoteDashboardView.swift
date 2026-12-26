import HeaterKit
import HeaterProtocol
import HeaterRelay
import SwiftUI

/// The remote phone's screen: status from the phone at the heater, with the
/// two things a remote phone may do. There is no start control here, and the
/// relay messages have no way to ask for one.
struct RemoteDashboardView: View {
    @Environment(AppModel.self) private var model
    let remote: RemoteHeater

    @State private var showingSettings = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let warning = remote.warning {
                    Banner(text: "Warning from the phone at the heater. " + Wording.warning(warning),
                           systemImage: "bell.badge.fill", tint: .red)
                }
                contactBanner
                if let failure = remote.lastFailure {
                    Banner(text: failure, systemImage: "exclamationmark.bubble", tint: .orange,
                           dismiss: { remote.dismissFailure() })
                }
                if let status = remote.liveStatus {
                    StatusPanel(status: status, usesFahrenheit: model.usesFahrenheit)
                    controls(status)
                } else {
                    NoStatusCard(last: lastReported, explanation: "Nothing has been received from the phone at the heater yet.")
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
            RemoteSettingsView()
        }
    }

    private var lastReported: (status: HeaterStatus, date: Date)? {
        guard let report = remote.report, let payload = report.status else { return nil }
        return (payload.status, report.statusDate ?? report.sentAt)
    }

    @ViewBuilder
    private var contactBanner: some View {
        if case .failing(let reason) = remote.link {
            Banner(text: reason, systemImage: "wifi.slash", tint: .red)
        } else if remote.report == nil {
            HStack(spacing: 12) {
                ProgressView()
                Text("Waiting for the phone at the heater…").font(.callout)
                Spacer(minLength: 0)
            }
            .padding()
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        } else if !remote.isLive {
            Banner(text: "The phone at the heater has stopped reporting. It may have lost signal or power, or the app there was closed. The heater's current state is unknown.",
                   systemImage: "exclamationmark.triangle.fill", tint: .red)
        } else if remote.report?.heaterConnected == false, remote.warning == nil {
            // Once the warning is up it says the same thing, with how long.
            Banner(text: "The heater is not answering the phone beside it. The heater's current state is unknown.",
                   systemImage: "exclamationmark.triangle.fill", tint: .orange)
        }
    }

    private func controls(_ status: HeaterStatus) -> some View {
        let busy = remote.pending != nil

        return VStack(spacing: 16) {
            TargetStepper(status: status, usesFahrenheit: model.usesFahrenheit) { value in
                Task { await remote.setTarget(value) }
            }

            if status.isOn {
                Button {
                    Task { await remote.stopHeater() }
                } label: {
                    PowerLabel(title: "Stop heater", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            Text("The heater can only be started at the heater, from the phone connected to it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .disabled(busy)
        .overlay(alignment: .top) {
            if busy { ProgressView().offset(y: -12) }
        }
    }
}

private struct RemoteSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Display") {
                    Toggle("Show temperatures in °F", isOn: Binding(
                        get: { model.usesFahrenheit },
                        set: { model.setUsesFahrenheit($0) }))
                }
                Section {
                    Button("Stop monitoring this heater", role: .destructive) {
                        dismiss()
                        model.forgetHeater()
                    }
                } footer: {
                    Text("This removes the pairing from this phone. To monitor again, share a new link from the phone at the heater.")
                }
                Section("Safety") {
                    SafetyNotice()
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}
