import HeaterKit
import HeaterProtocol
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let store: HeaterStore

    @State private var pinText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Display") {
                    Toggle("Show temperatures in °F", isOn: Binding(
                        get: { model.usesFahrenheit },
                        set: { model.setUsesFahrenheit($0) }))
                }

                if model.source != .demo {
                    Section {
                        TextField("PIN", text: $pinText)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .onChange(of: pinText) { _, new in applyPIN(new) }
                    } header: {
                        Text("Heater PIN")
                    } footer: {
                        Text("Four digits, 1234 unless it was changed on the heater. With the wrong PIN the heater will not answer.")
                    }
                }

                if let transport = model.demoTransport {
                    Section("Demo controls") {
                        Button("Cause fault E-03") { transport.heater.injectFault(code: 3) }
                        Button("Clear fault") { transport.heater.clearFault() }
                        Button("Drop the connection") { transport.dropLink() }
                        Button("Stop answering") { transport.repliesToDrop = .max }
                        Button("Answer again") { transport.repliesToDrop = 0 }
                    }
                }

                SharingSection()

                Section {
                    Button(model.source == .demo ? "Leave demo" : "Forget this heater", role: .destructive) {
                        dismiss()
                        model.forgetHeater()
                    }
                } header: {
                    Text(model.heaterName)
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
            .onAppear { pinText = String(format: "%04d", model.pin.value) }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private func applyPIN(_ text: String) {
        guard text.count == 4, let value = Int(text), let pin = PIN(value), pin != model.pin else { return }
        model.setPIN(pin)
    }
}
