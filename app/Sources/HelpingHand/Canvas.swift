import AppKit

/// Shows what Claude and the user drew on top of the shared window, and lets the user draw and erase.
final class CanvasView: NSView {
    private static let fadeDistance: CGFloat = 20
    private static let fadedAlpha: CGFloat = 0.5
    private static let fadeDuration: CGFloat = 0.15
    private static let fadeInterval: CGFloat = 1.0 / 30

    var drawings: [Drawing] = [] {
        didSet {
            elements = drawings.flatMap(\.elements)
            resetFading()
        }
    }
    var strokes: [Stroke] = [] { didSet { needsDisplay = true } }
    var tool: Tool? {
        didSet {
            unfinished = nil
            erasedTo = nil
            resetFading()
        }
    }

    /// Replaceable so tests can move it.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    /// Everything Claude drew, and how visible each one is right now.
    private var elements: [Element] = []
    private var alphas: [CGFloat] = []
    private var fadeTimer: Timer?

    /// The stroke being drawn.
    private var unfinished: Stroke? { didSet { needsDisplay = true } }
    private var erasedTo: CGPoint?

    var isEmpty: Bool { drawings.isEmpty && strokes.isEmpty && unfinished == nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for (element, alpha) in zip(elements, alphas) {
            // Fade each one as a whole, so its outline doesn't show through.
            context.saveGState()
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            element.draw(in: bounds)
            context.endTransparencyLayer()
            context.restoreGState()
        }
        for stroke in strokes { stroke.draw() }
        unfinished?.draw()
    }

    // MARK: Fading

    /// What Claude drew fades while the pointer is near, to show what is under it. Not while the user
    /// draws or erases, since they aren't using the window then.
    private func resetFading() {
        alphas = elements.map { _ in 1 }
        needsDisplay = true
        fadeTimer?.invalidate()
        fadeTimer = nil
        guard !elements.isEmpty, tool == nil else { return }
        // Clicks go through this window, so it isn't told when the pointer moves.
        let timer = Timer(timeInterval: Self.fadeInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateFading() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private func updateFading() {
        guard let window, !isHidden else { return }
        let point = convert(window.convertPoint(fromScreen: pointer()), from: nil)
        let step = (1 - Self.fadedAlpha) * Self.fadeInterval / Self.fadeDuration
        let new = zip(elements, alphas).map { element, alpha in
            element.isNear(point, within: Self.fadeDistance, in: bounds)
                ? max(alpha - step, Self.fadedAlpha) : min(alpha + step, 1)
        }
        guard new != alphas else { return }
        alphas = new
        needsDisplay = true
    }

    // MARK: Pointer

    /// Draw right away, even though another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Stay right above the shared window instead of coming to the front on a click.
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        let point = convert(event.locationInWindow, from: nil)
        switch tool {
        case .draw: unfinished = Stroke(from: point, color: AppState.shared.penColor)
        case .erase: erase(to: point)
        case nil: break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch tool {
        case .draw: unfinished?.add(point)
        case .erase: erase(to: point)
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let unfinished { AppState.shared.strokes.append(unfinished) }
        unfinished = nil
        erasedTo = nil
    }

    /// Erases everything touched on the way: single strokes, or a whole drawing by Claude.
    private func erase(to point: CGPoint) {
        let eraser = Eraser(from: erasedTo ?? point, to: point)
        erasedTo = point
        let state = AppState.shared
        if strokes.contains(where: { $0.isTouched(by: eraser) }) {
            state.strokes.removeAll { $0.isTouched(by: eraser) }
        }
        if drawings.contains(where: { $0.isTouched(by: eraser, in: bounds) }) {
            state.drawings.removeAll { $0.isTouched(by: eraser, in: bounds) }
        }
    }

    // MARK: Cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        if tool != nil { NSCursor.crosshair.set() }
    }
}
