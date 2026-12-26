import HeaterBLE
import SwiftUI

/// First-run screen: pick the heater from nearby Bluetooth devices, or try
/// the demo heater.
struct PairingView: View {
    @Environment(AppModel.self) private var model
    @State private var scanner = BLEScanner()

    var body: some View {
        List {
            Section {
                Text("Power the heater and close the vendor's app, then pick the heater below. Only one app can be connected to it at a time.")
                    .foregroundStyle(.secondary)
            }

            if model.allowsBluetooth {
                Section("Nearby devices") {
                    if let problem = scanner.problem {
                        Label(Wording.transportError(problem), systemImage: "exclamationmark.triangle")
                    } else if scanner.devices.isEmpty {
                        HStack {
                            ProgressView()
                            Text("Searching…").padding(.leading, 8)
                        }
                    }
                    ForEach(scanner.devices) { device in
                        Button {
                            scanner.stop()
                            model.select(id: device.id, name: device.name)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(device.name)
                                    if device.advertisesHeaterService {
                                        Text("Looks like a heater")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text("\(device.rssi) dBm")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            }

            Section {
                Button("Try the demo heater") { model.startDemo() }
                    .frame(minHeight: 44)
            } footer: {
                Text("The demo is a simulated heater inside the app. Nothing is sent over Bluetooth.")
            }

            Section("Safety") {
                SafetyNotice()
            }
        }
        .navigationTitle("Choose heater")
        .onAppear { if model.allowsBluetooth { scanner.start() } }
        .onDisappear { scanner.stop() }
    }
}

struct SafetyNotice: View {
    var body: some View {
        Text("A diesel heater burns fuel. Use a carbon monoxide alarm, keep the exhaust outside and the space ventilated, and do not rely on this app for safety. Starting the heater from a distance means nobody may be there to notice a problem.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}
