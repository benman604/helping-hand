import AppKit
import Combine
import SwiftUI

/// Owns the floating menu bar's panel.
@MainActor
final class BarController {
    static let shared = BarController()

    /// Also there while hidden, so labels can keep clear of where it comes back.
    private(set) lazy var bar: FloatingPanel = {
        let panel = FloatingPanel(content: FloatingBar(), hover: .shared, idleAlpha: 0.65)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.maxY - panel.frame.height - 12))
        }
        return panel
    }()
    private var subscription: AnyCancellable?

    /// The floating menu bar is visible while something is shared and the user is in it.
    func start() {
        subscription = AppState.shared.$current
            .combineLatest(AppState.shared.$isInFocus)
            .map { $0 != nil && $1 }
            .removeDuplicates()
            // @Published fires before the value is set; wait so the bar sees the new value.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isVisible in
                guard let self else { return }
                if isVisible {
                    bar.orderFrontRegardless()
                    bar.updateHover()
                } else {
                    bar.orderOut(nil)
                }
            }
    }
}

/// A panel that can be dragged from anywhere, including its buttons, and that
/// can turn slightly transparent while the pointer is elsewhere.
final class FloatingPanel: NSPanel {
    private static let dragThreshold: CGFloat = 4

    /// Replaceable so tests can drive a drag.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    private let hover: BarHover
    private let idleAlpha: CGFloat
    private let takesText: Bool
    private var dragStart: (pointer: NSPoint, origin: NSPoint)?
    private var isDragging = false
    private var isTextClicked = false
    private var targetAlpha: CGFloat = 1
    private var systemAppearance: AnyCancellable?

    init(content: some View, hover: BarHover, idleAlpha: CGFloat, takesText: Bool = false) {
        self.hover = hover
        self.idleAlpha = idleAlpha
        self.takesText = takesText
        let content = content.environmentObject(hover)
        let view = FirstClickHostingView(rootView: AnyView(content))
        super.init(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = view
        // Above the border around a shared display.
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // A dark window's shadow comes with a hard outline, so only what is inside gets to be dark.
        appearance = NSAppearance(named: .aqua)
        systemAppearance = NSApp.publisher(for: \.effectiveAppearance).sink { [weak view] in view?.appearance = $0 }
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        // SwiftUI's own hover tracking is unreliable while another app is active.
        view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        view.sizingOptions = []
        view.rootView = AnyView(content.onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.fit($0) })
    }

    /// Only clicking the text field takes the keyboard from the app the user is working in.
    override var canBecomeKey: Bool { takesText && (isTextClicked || isKeyWindow) }

    /// Gives the keyboard back to that app.
    func releaseKeyboard() {
        guard isKeyWindow else { return }
        makeFirstResponder(nil)
        // macOS only moves the keyboard on when the window goes away. It is back before anyone sees that.
        orderOut(nil)
        orderFrontRegardless()
    }

    /// These normally come from the Edit menu, which a menu bar app doesn't show.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let action: Selector? = switch (event.modifierFlags.intersection([.command, .shift, .option, .control]), event.charactersIgnoringModifiers) {
        case (.command, "x"): #selector(NSText.cut)
        case (.command, "c"): #selector(NSText.copy(_:))
        case (.command, "v"): #selector(NSText.paste)
        case (.command, "a"): #selector(NSText.selectAll)
        case (.command, "z"): Selector(("undo:"))
        default: nil
        }
        guard let action else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }

    /// Grows or shrinks at the bottom, so the buttons stay where they are.
    private func fit(_ size: CGSize) {
        guard size != frame.size else { return }
        var new = NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
        if let visible = screen?.visibleFrame { new.origin.y = max(new.minY, visible.minY) }
        setFrame(new, display: true)
        invalidateShadow()
    }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseMoved(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }

    func updateHover() {
        guard !isDragging else { return }
        let point = pointer()
        let inside = frame.contains(point)
        // SwiftUI coordinates start at the top left.
        hover.update(inside ? CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y) : nil)

        let alpha = inside ? 1 : idleAlpha
        guard alpha != targetAlpha else { return }
        targetAlpha = alpha
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            animator().alphaValue = alpha
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            // Dragging the slider or selecting text shouldn't drag the panel.
            let point = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            let isFixed = hover.undraggable.contains(point)
            dragStart = isFixed ? nil : (pointer(), frame.origin)
            isTextClicked = takesText && isFixed
            if isTextClicked { makeKey() }
            super.sendEvent(event)
            isTextClicked = false
        case .leftMouseDragged:
            guard let start = dragStart else { return super.sendEvent(event) }
            let now = pointer()
            let dx = now.x - start.pointer.x, dy = now.y - start.pointer.y
            if !isDragging, hypot(dx, dy) >= Self.dragThreshold {
                isDragging = true
                hover.update(nil)
                // Release any pressed button without triggering it.
                sendMouseUpOutside(like: event)
            }
            if isDragging { setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy)) }
        case .leftMouseUp:
            let isOutsideText = dragStart != nil
            dragStart = nil
            if isDragging {
                isDragging = false
                updateHover()
            } else {
                super.sendEvent(event)
                // Clicking anything but the text field means the user is done typing.
                if isOutsideText { releaseKeyboard() }
            }
        default:
            super.sendEvent(event)
        }
    }

    private func sendMouseUpOutside(like event: NSEvent) {
        let outside = NSPoint(x: -10_000, y: -10_000)
        for type in [NSEvent.EventType.leftMouseDragged, .leftMouseUp] {
            if let fake = NSEvent.mouseEvent(
                with: type, location: outside, modifierFlags: [], timestamp: event.timestamp,
                windowNumber: windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: 0) {
                super.sendEvent(fake)
            }
        }
    }
}

/// Lets bar buttons respond to the first click while another app is active.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
