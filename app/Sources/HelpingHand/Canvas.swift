import AppKit

/// Shows what Claude and the user drew on top of the shared window, and lets the user draw and erase.
final class CanvasView: NSView {
    var drawings: [Drawing] = [] { didSet { needsDisplay = true } }
    var strokes: [Stroke] = [] { didSet { needsDisplay = true } }
    var tool: Tool? {
        didSet {
            unfinished = nil
            erasedTo = nil
            needsDisplay = true
        }
    }

    /// The stroke being drawn.
    private var unfinished: Stroke? { didSet { needsDisplay = true } }
    private var erasedTo: CGPoint?

    var isEmpty: Bool { drawings.isEmpty && strokes.isEmpty && unfinished == nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if tool != nil {
            // Clicks go through fully transparent parts of a window, so make it barely visible.
            NSColor(white: 0, alpha: 0.01).setFill()
            bounds.fill()
        }
        for drawing in drawings { drawing.draw(in: bounds) }
        for stroke in strokes { stroke.draw() }
        unfinished?.draw()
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
        case .draw: unfinished = Stroke(from: point)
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
