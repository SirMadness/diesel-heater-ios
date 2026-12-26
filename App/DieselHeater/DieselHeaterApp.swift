import HeaterUI
import SwiftUI

/// The app is a thin shell: everything lives in the Swift package at the
/// repository root so it can be built and tested without Xcode.
@main
struct DieselHeaterApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
