import SwiftUI

/// The app's top-level view. The app target only has to show this.
public struct RootView: View {
    @State private var model: AppModel

    /// - Parameter allowsBluetooth: pass false to offer only the demo heater.
    public init(allowsBluetooth: Bool = true) {
        _model = State(initialValue: AppModel(allowsBluetooth: allowsBluetooth))
    }

    public var body: some View {
        NavigationStack {
            if let remote = model.remote {
                RemoteDashboardView(remote: remote)
            } else if let store = model.store {
                DashboardView(store: store)
            } else {
                PairingView()
            }
        }
        .environment(model)
        #if canImport(UIKit)
        // The phone at the heater has to stay awake to keep reporting.
        .onChange(of: model.bridge != nil, initial: true) { _, sharing in
            UIApplication.shared.isIdleTimerDisabled = sharing
        }
        #endif
    }
}
