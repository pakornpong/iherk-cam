import SwiftUI

@main struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// An iPad can be either a camera or a receive-only screen for photos shot on the iPhone.
struct RootView: View {
    @AppStorage("deviceRole") private var role = DeviceRole.camera

    var body: some View {
        if role == .receiver, UIDevice.current.userInterfaceIdiom == .pad {
            ReceiverView { role = .camera }
        } else {
            ContentView()
        }
    }
}

enum DeviceRole: String {
    case camera, receiver
}
