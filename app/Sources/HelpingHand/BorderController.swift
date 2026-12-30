import AppKit
import Combine

/// Draws a semitransparent green border around the shared window or display, like Zoom,
/// with what Claude and the user drew inside it. This is its own window that follows the shared one,
/// and clicks go through it unless the user picked a tool.
/// Only window bounds and order are read, which needs no permission.
@MainActor
final class BorderController {
    static let shared = BorderController()

    private static let thickness: CGFloat = 4
    private static let idleInterval = 0.1
    private static let movingInterval = 1.0 / 60
    /// Drawings hide while the window moves, until it has been still for this long.
    private static let settleTime = 0.2

    private var target: SharedItem.Source?
    private var subscriptions: Set<AnyCancellable> = []
    private var areDrawingsHidden = false
    private let canvas = CanvasView()
    private var timer: Timer?
    private var lastMove = Date.distantPast
    /// Windows in front of the target when we last placed the border.
    private var lastAbove: [CGWindowID] = []

    private lazy var panel: NSPanel = {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderColor = NSColor(srgbRed: 0.14, green: 0.85, blue: 0.35, alpha: 0.5).cgColor
        view.layer?.borderWidth = Self.thickness
        view.layer?.cornerCurve = .continuous
        view.addSubview(canvas)
        panel.contentView = view
        return panel
    }()

    func start() {
        AppState.shared.$current
            .map { $0?.id }
            .removeDuplicates()
            .sink { [weak self] in self?.follow($0) }
            .store(in: &subscriptions)
        // They are about the current step, so they don't fit while the user reads an earlier one.
        AppState.shared.$drawings
            .combineLatest(Guide.shared.$session.map { $0?.viewed != nil }.removeDuplicates())
            .sink { [weak self] drawings, isReadingBack in self?.canvas.drawings = isReadingBack ? [] : drawings }
            .store(in: &subscriptions)
        BarHover.guide.$step
            .sink { [weak self] in self?.canvas.highlightedStep = $0 }
            .store(in: &subscriptions)
        canvas.onPointAt = { step in
            // Assigning publishes, even if it stays the same.
            if BarHover.guide.shapeStep != step { BarHover.guide.shapeStep = step }
        }
        AppState.shared.$strokes
            .sink { [weak self] in self?.canvas.strokes = $0 }
            .store(in: &subscriptions)
        AppState.shared.$tool
            .sink { [weak self] in
                self?.canvas.tool = $0
                self?.panel.ignoresMouseEvents = $0 == nil
                // Clicks go through fully transparent parts of a window, so make it barely visible.
                self?.panel.contentView?.layer?.backgroundColor = $0 == nil ? nil : CGColor(gray: 0, alpha: 0.01)
            }
            .store(in: &subscriptions)
        AppState.shared.$opacity
            .sink { [weak self] in self?.canvas.alphaValue = $0 }
            .store(in: &subscriptions)
    }

    /// Where the bar and the step guide are on top of the shared window, in points from its top left.
    /// Includes the bar while it is hidden, since it comes back when the user clicks the window.
    var coveredAreas: [CGRect] {
        guard panel.isVisible else { return [] }
        return NSApp.windows
            .filter { $0 is FloatingPanel && ($0.isVisible || $0 === BarController.shared.bar) }
            .map { canvas.convert(panel.convertFromScreen($0.frame), from: nil) }
            .filter(canvas.bounds.intersects)
    }

    /// Takes the drawings off the screen for a moment, to capture what is under them.
    func hideDrawings(_ hide: Bool) async {
        areDrawingsHidden = hide
        guard !canvas.isEmpty else { return }
        canvas.isHidden = hide
        if hide { try? await Task.sleep(for: .milliseconds(80)) }
    }

    private func follow(_ source: SharedItem.Source?) {
        timer?.invalidate()
        panel.orderOut(nil)
        target = source
        lastAbove = []
        if source != nil { update() }
    }

    private func update() {
        switch target {
        case .window(let id):
            updateWindow(id)
            updateFocus(id)
        case .display(let id):
            updateDisplay(id)
            AppState.shared.setInFocus(true)
        case .unknown:
            return AppState.shared.setInFocus(true)
        case nil: return
        }
        canvas.isHidden = areDrawingsHidden || Date().timeIntervalSince(lastMove) < Self.settleTime
        // Check quickly while the window moves, slowly otherwise.
        let interval = Date().timeIntervalSince(lastMove) < 0.5 ? Self.movingInterval : Self.idleInterval
        let next = Timer(timeInterval: interval, repeats: false) { _ in
            Task { @MainActor in BorderController.shared.update() }
        }
        timer?.invalidate()
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private func updateWindow(_ id: CGWindowID) {
        guard let info = windowInfo(id),
              info[kCGWindowIsOnscreen] as? Bool == true,
              let dictionary = info[kCGWindowBounds] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dictionary),
              let primary = NSScreen.screens.first else {
            // Minimized, hidden, or on another Space.
            panel.orderOut(nil)
            lastAbove = []
            return
        }

        // Window list coordinates start at the top left of the primary screen.
        let frame = NSRect(x: bounds.minX, y: primary.frame.height - bounds.maxY, width: bounds.width, height: bounds.height)
            .insetBy(dx: -Self.thickness, dy: -Self.thickness)
        if panel.frame != frame {
            // What the drawings pointed at has probably moved.
            if panel.frame.size != frame.size { AppState.shared.clearCanvas() }
            canvas.isHidden = true
            panel.setFrame(frame, display: true)
            canvas.frame = NSRect(origin: .zero, size: frame.size).insetBy(dx: Self.thickness, dy: Self.thickness)
            lastMove = Date()
        }
        panel.level = NSWindow.Level(info[kCGWindowLayer] as? Int ?? 0)
        panel.contentView?.layer?.cornerRadius = 20
        canvas.cornerRadius = 20 - Self.thickness

        // Sit directly above the shared window, so windows covering it cover the border too.
        // If something else holds that spot (e.g. a sheet), only retry when the order changes.
        let above = windowsAbove(id)
        let border = CGWindowID(panel.windowNumber)
        if !panel.isVisible || !above.contains(border) || (above.last != border && above != lastAbove) {
            panel.order(.above, relativeTo: Int(id))
            lastAbove = windowsAbove(id)
        }
    }

    private func updateDisplay(_ id: CGDirectDisplayID) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { $0.deviceDescription[key] as? CGDirectDisplayID == id }) else {
            return panel.orderOut(nil)
        }
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
        canvas.frame = NSRect(origin: .zero, size: screen.frame.size)
        panel.contentView?.layer?.cornerRadius = 0
        canvas.cornerRadius = 0
        panel.level = .statusBar
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func updateFocus(_ id: CGWindowID) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // Our own alerts don't mean the user went elsewhere.
        guard front != getpid() else { return }
        let info = windowInfo(id)
        let above = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, id) as? [[CFString: Any]] ?? []
        AppState.shared.setInFocus(info.map { Self.isInFocus($0, above: above, frontApp: front) } ?? false)
    }

    /// Whether the shared window is the front one of the active app. Dialogs and panels
    /// inside its bounds count as part of it.
    static func isInFocus(_ window: [CFString: Any], above: [[CFString: Any]], frontApp: pid_t?) -> Bool {
        func bounds(_ info: [CFString: Any]) -> CGRect {
            (info[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .null
        }
        guard let frontApp, window[kCGWindowOwnerPID] as? pid_t == frontApp,
              window[kCGWindowIsOnscreen] as? Bool == true else { return false }
        let area = bounds(window)
        return !above.contains {
            $0[kCGWindowOwnerPID] as? pid_t == frontApp
                && $0[kCGWindowLayer] as? Int == window[kCGWindowLayer] as? Int
                && $0[kCGWindowAlpha] as? Double != 0
                && !area.contains(bounds($0))
        }
    }

    /// On-screen windows in front of `id`, front to back.
    private func windowsAbove(_ id: CGWindowID) -> [CGWindowID] {
        let list = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, id) as? [[CFString: Any]] ?? []
        return list.compactMap { $0[kCGWindowNumber] as? CGWindowID }
    }
}

/// The border sticks out a little, also under the menu bar when the shared window is maximized.
/// macOS would push it down, so it would never be where the shared window is.
private final class OverlayPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private extension NSWindow.Level {
    init(_ layer: Int) { self.init(rawValue: layer) }
}
