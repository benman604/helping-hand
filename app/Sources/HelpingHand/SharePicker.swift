import AppKit
import ScreenCaptureKit

/// Wraps the macOS share picker. Each pick returns a filter that only covers
/// what the user chose, so the app never asks for Screen Recording permission.
@MainActor
final class SharePicker: NSObject, SCContentSharingPickerObserver {
    static let shared = SharePicker()

    private let picker = SCContentSharingPicker.shared

    func start() {
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow, .singleDisplay]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        picker.defaultConfiguration = config
        picker.add(self)
    }

    func present() {
        picker.isActive = true
        picker.present()
    }

    /// Removes the app from the system's sharing controls.
    func deactivate() { picker.isActive = false }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in AppState.shared.share(SharedItem(filter: filter)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in AppState.shared.pickerClosedWithoutSharing() }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        NSLog("Share picker failed: \(error)")
        Task { @MainActor in
            AppState.shared.pickerClosedWithoutSharing()
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}
