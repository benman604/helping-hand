import SwiftUI

@main
struct HelpingHandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra("Helping Hand", systemImage: state.current == nil ? "hand.point.up.left" : "hand.point.up.left.fill") {
            Button(state.current == nil ? "Share" : "Share something else") {
                Access.shared.pickerClosed() // This pick isn't for whoever is asking.
                SharePicker.shared.present()
            }
            if let current = state.current {
                Button("Stop sharing \(current.title)") { state.stop() }
            }
            Divider()
            Button("Quit Helping Hand") { NSApp.terminate(nil) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.shared.start()
        SharePicker.shared.start()
        BarController.shared.start()
        BorderController.shared.start()
        GuideController.shared.start()
        AccessController.shared.start()
        BridgeServer.start()
    }
}
