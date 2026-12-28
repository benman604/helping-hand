import AppKit

/// Shows what Claude and the user drew on top of the shared window, and lets the user draw and erase.
final class CanvasView: NSView {
    private static let fadeDistance: CGFloat = 20
    private static let fadedAlpha: CGFloat = 0.5
    private static let fadeDuration: CGFloat = 0.15
    private static let fadeInterval: CGFloat = 1.0 / 30
    /// How dark the rest of the window gets around a highlighted shape, and how visible other shapes stay.
    private static let dimming: CGFloat = 0.55
    private static let dimmedAlpha: CGFloat = 0.25

    var drawings: [Element] = [] { didSet { resetFading() } }
    var strokes: [Stroke] = [] { didSet { needsDisplay = true } }
    var tool: Tool? {
        didSet {
            unfinished = nil
            erasedTo = nil
            resetFading()
        }
    }

    /// The user points at this step in the step guide, so its shapes stand out.
    var highlightedStep: Int?
    /// Tells which step's shape the pointer is on.
    var onPointAt: (Int?) -> Void = { _ in }

    /// Of what is shared, so dimming doesn't stick out.
    var cornerRadius: CGFloat = 0

    /// Replaceable so tests can move it.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    /// How visible each of `drawings` is right now.
    private var alphas: [CGFloat] = []
    /// How highlighted each of them is, and how dark everything else.
    private var highlights: [CGFloat] = []
    private var dim: CGFloat = 0
    private var fadeTimer: Timer?

    /// The stroke being drawn.
    private var unfinished: Stroke? { didSet { needsDisplay = true } }
    private var erasedTo: CGPoint?

    var isEmpty: Bool { drawings.isEmpty && strokes.isEmpty && unfinished == nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if dim > 0 { drawDimming(in: context) }
        for ((drawing, alpha), highlight) in zip(zip(drawings, alphas), highlights) {
            // Fade each one as a whole, so its outline doesn't show through.
            context.saveGState()
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            drawing.draw(in: bounds, highlight: highlight)
            context.endTransparencyLayer()
            context.restoreGState()
        }
        for stroke in strokes { stroke.draw() }
        unfinished?.draw()
    }

    /// Darkens the window, except for what the highlighted shapes are about.
    private func drawDimming(in context: CGContext) {
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(gray: 0, alpha: Self.dimming * dim)
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        context.fillPath()
        context.setBlendMode(.destinationOut)
        for (drawing, highlight) in zip(drawings, highlights) where highlight > 0 {
            context.setFillColor(gray: 0, alpha: highlight)
            context.addPath(drawing.spotlight(in: bounds))
            context.fillPath()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: Fading

    /// What Claude drew fades while the pointer is near, to show what is under it. Not while the user
    /// draws or erases, since they aren't using the window then.
    private func resetFading() {
        alphas = drawings.map { _ in 1 }
        highlights = drawings.map { _ in 0 }
        dim = 0
        needsDisplay = true
        fadeTimer?.invalidate()
        fadeTimer = nil
        guard !drawings.isEmpty else { return onPointAt(nil) }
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
        let isHighlighting = highlightedStep != nil && drawings.contains { $0.step == highlightedStep }
        let newAlphas = zip(drawings, alphas).map { drawing, alpha in
            let isNear = tool == nil && drawing.isNear(point, within: Self.fadeDistance, in: bounds)
            let target = isHighlighting ? (drawing.step == highlightedStep ? 1 : Self.dimmedAlpha) : isNear ? Self.fadedAlpha : 1
            return Self.approach(target, from: alpha, range: 1 - Self.fadedAlpha)
        }
        let newHighlights = zip(drawings, highlights).map { drawing, highlight in
            Self.approach(isHighlighting && drawing.step == highlightedStep ? 1 : 0, from: highlight, range: 1)
        }
        let newDim = Self.approach(isHighlighting ? 1 : 0, from: dim, range: 1)
        onPointAt(tool == nil ? drawings.first { $0.step != nil && $0.isNear(point, within: 3, in: bounds) }?.step : nil)
        guard newAlphas != alphas || newHighlights != highlights || newDim != dim else { return }
        (alphas, highlights, dim) = (newAlphas, newHighlights, newDim)
        needsDisplay = true
    }

    /// The next value on the way to `target`. Crossing `range` takes `fadeDuration`.
    private static func approach(_ target: CGFloat, from value: CGFloat, range: CGFloat) -> CGFloat {
        let step = range * fadeInterval / fadeDuration
        return value < target ? min(value + step, target) : max(value - step, target)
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

    /// Erases everything touched on the way: strokes by the user, and shapes by Claude with their notes.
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
