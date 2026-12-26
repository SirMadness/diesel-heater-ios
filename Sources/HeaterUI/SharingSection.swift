import HeaterRelay
import SwiftUI

/// The part of Settings, on the phone at the heater, that shares the heater
/// with another phone through a relay.
struct SharingSection: View {
    @Environment(AppModel.self) private var model

    @State private var server = ""
    @State private var token = ""
    @State private var problem: String?

    var body: some View {
        if let pairing = model.sharing {
            Section {
                ShareLink(item: pairing.link) {
                    Label("Send the link to the other phone", systemImage: "square.and.arrow.up")
                }
                Button("Stop sharing", role: .destructive) { model.stopSharing() }
            } header: {
                Text("Remote monitoring")
            } footer: {
                Text("Sharing through \(pairing.server.host() ?? "the relay"). Send the link straight to your other phone, for example by AirDrop. Anyone who has it can watch this heater, stop it and change its target, so do not post it anywhere. Nobody can start the heater remotely.")
            }
        } else {
            Section {
                TextField("Relay address, e.g. https://relay.example.org", text: $server)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                TextField("Relay token", text: $token)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Button("Start sharing") { start() }
                    .disabled(server.isEmpty || token.isEmpty)
                if let problem {
                    Text(problem).foregroundStyle(.red).font(.footnote)
                }
            } header: {
                Text("Remote monitoring")
            } footer: {
                Text("Lets a second phone watch this heater over the internet through a relay you run. This phone must stay near the heater, plugged in, with the app open. The second phone can stop the heater and change its target, but cannot start it.")
            }
        }
    }

    private func start() {
        do {
            try model.startSharing(server: server, token: token)
            problem = nil
        } catch {
            problem = Self.describe(error)
        }
    }

    static func describe(_ error: RelayPairing.InputError) -> String {
        switch error {
        case .badServerAddress: "That is not a usable address. It should start with https://."
        case .needsHTTPS: "The relay must be reached over https, unless it is on your own network."
        case .missingToken: "Enter the relay's token."
        case .badLink: "That is not a heater sharing link."
        }
    }
}
