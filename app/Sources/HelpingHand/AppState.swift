import AppKit
import Combine
import ScreenCaptureKit

/// What the pointer does on the shared window. Without a tool, clicks go through to it.
enum Tool { case draw, erase }

/// A window or display the user picked in the system share picker.
struct SharedItem: Identifiable {
    enum Source: Hashable {
        case window(CGWindowID)
        case display(CGDirectDisplayID)
        /// The system did not say what was picked. Can still be captured.
        case unknown(UUID)
    }

    let id: Source
    let title: String
    let filter: SCContentFilter

    /// In points. The filter only knows the size a window had when it was picked.
    var currentSize: CGSize {
        if case .window(let id) = id, let bounds = windowInfo(id)?[kCGWindowBounds],
           let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary), !frame.isEmpty { return frame.size }
        return filter.contentRect.size
    }

    var stillExists: Bool {
        switch id {
        case .window(let id):
            return windowInfo(id) != nil
        case .display(let id):
            return CGDisplayIsOnline(id) != 0
        case .unknown:
            return true
        }
    }
}

/// Looks up a window even if it is minimized, hidden, or on another Space.
/// (`CGWindowListCopyWindowInfo` with `.optionIncludingWindow` skips those.)
func windowInfo(_ id: CGWindowID) -> [CFString: Any]? {
    var value = UnsafeRawPointer(bitPattern: UInt(id))
    let ids = CFArrayCreate(nil, &value, 1, nil)
    return (CGWindowListCreateDescriptionFromArray(ids) as? [[CFString: Any]])?.first
}

extension SharedItem {
    init(filter: SCContentFilter) {
        self.filter = filter
        if filter.style == .display, let display = filter.includedDisplays.first {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            let screen = NSScreen.screens.first { $0.deviceDescription[key] as? CGDirectDisplayID == display.displayID }
            id = .display(display.displayID)
            title = screen?.localizedName ?? "Screen"
        } else if let window = filter.includedWindows.first {
            id = .window(window.windowID)
            title = [window.title, window.owningApplication?.applicationName]
                .compactMap { $0 }.first { !$0.isEmpty } ?? "Window"
        } else {
            id = .unknown(UUID())
            title = "Shared content"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    /// What is being shared right now, if anything.
    @Published private(set) var current: SharedItem? {
        didSet {
            if current == nil && oldValue != nil {
                SharePicker.shared.deactivate()
                Guide.shared.close()
                Access.shared.sharingStopped()
            }
            if current?.id != oldValue?.id {
                clearCanvas()
                tool = nil
                Looks.removeAll()
            }
        }
    }
    /// What Claude drew on the shared window.
    @Published var drawings: [Element] = []
    /// What the user drew on it.
    @Published var strokes: [Stroke] = []
    @Published private(set) var tool: Tool?
    @Published var penColor = PenColor.blue
    /// Of everything drawn, as the user sees it. Claude always sees strokes in full.
    @Published var opacity = 1.0
    @Published var isOpacityOpen = false
    /// Whether the user is in the shared window. Always true for a display.
    @Published private(set) var isInFocus = false
    @Published private(set) var screenshotSaved = false

    private var timer: Timer?
    private var savedReset: Task<Void, Never>?

    func start() {
        // Stop sharing when the window or display goes away.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                let state = AppState.shared
                if let current = state.current, !current.stillExists { state.stop() }
            }
        }
    }

    // MARK: Sharing

    /// Replaces whatever was shared before.
    func share(_ item: SharedItem) { current = item }

    func stop() { current = nil }

    /// Stops if this pick is still the shared one. Only a new pick can be captured again.
    func expire(_ item: SharedItem) {
        if current?.filter === item.filter { stop() }
    }

    func pickerClosedWithoutSharing() {
        Access.shared.pickerClosed()
        if current == nil { SharePicker.shared.deactivate() }
    }

    // MARK: Drawing

    /// Picks a tool up, or puts it away if it was in use.
    func toggle(_ tool: Tool) {
        self.tool = self.tool == tool ? nil : tool
        isOpacityOpen = false // It takes the place of the colors.
    }

    func setInFocus(_ isInFocus: Bool) {
        guard isInFocus != self.isInFocus else { return }
        self.isInFocus = isInFocus
        // The bar hides, and a tool in use would block the click that brings the window and the bar back.
        if !isInFocus {
            tool = nil
            isOpacityOpen = false
        }
    }

    /// Shows what Claude drew, with the notes where they hide the least of the window.
    func show(_ elements: [Element], on screenshot: Screenshot) {
        drawings = Labels.place(elements, around: strokes, covered: BorderController.shared.coveredAreas, on: screenshot)
    }

    func clearCanvas() {
        drawings = []
        strokes = []
    }

    // MARK: Debug

    /// Draws samples in place of what Claude drew, and saves a screenshot with them. They stay, to try things on.
    func saveDebugScreenshot() async {
        guard let item = current else { return }
        do {
            try await DebugDump.save(item)
        } catch {
            NSLog("Screenshot failed: \(error)")
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
            return
        }
        // Briefly show a checkmark on the Debug button.
        screenshotSaved = true
        savedReset?.cancel()
        savedReset = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { screenshotSaved = false }
        }
    }
}
