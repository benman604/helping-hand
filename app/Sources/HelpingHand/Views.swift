import SwiftUI

/// Which button of a floating panel is under the pointer. Fed by `FloatingPanel`.
@MainActor
final class BarHover: ObservableObject {
    static let shared = BarHover()
    static let guide = BarHover()
    static let access = BarHover()

    @Published private(set) var button: String?
    var frames: [String: CGRect] = [:]
    /// Where dragging does something else than move the panel: the opacity slider or the text field.
    var undraggable = CGRect.null

    /// Text in the step guide that is about a shape. It has several areas if it wraps.
    struct StepArea: Equatable {
        let step: Int
        let frame: CGRect
    }

    /// Which of these is under the pointer.
    @Published private(set) var step: Int?
    /// The other way around: whose shape on the canvas the pointer is on.
    @Published var shapeStep: Int?
    /// Measured from `stepOrigin`. The text may change under a resting pointer.
    var stepAreas: [StepArea] = [] { didSet { if stepAreas != oldValue { update(point) } } }
    var stepOrigin = CGPoint.zero { didSet { if stepOrigin != oldValue { update(point) } } }
    private var point: CGPoint?

    func update(_ point: CGPoint?) {
        self.point = point
        let hitStep = point.flatMap { point in
            stepAreas.first { $0.frame.offsetBy(dx: stepOrigin.x, dy: stepOrigin.y).insetBy(dx: -1, dy: -2).contains(point) }?.step
        }
        if hitStep != step { step = hitStep }
        let hit = point.flatMap { point in frames.first { $0.value.contains(point) }?.key }
        if hit != button { button = hit }
    }
}

struct FloatingBar: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 4) {
            buttons
            if state.isOpacityOpen {
                OpacitySlider(value: $state.opacity)
            } else if state.tool == .draw {
                HStack(spacing: 8) {
                    ForEach(PenColor.allCases, id: \.self) { color in
                        ColorButton(color: color, isSelected: state.penColor == color) { state.penColor = color }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(GlassBackground())
        .fixedSize()
    }

    private var buttons: some View {
        // The gaps between buttons are deliberate: they are calm places to grab and drag.
        HStack(spacing: 14) {
            BarButton(title: "Draw", icon: "highlighter", isSelected: state.tool == .draw) { state.toggle(.draw) }
            BarButton(title: "Eraser", icon: "eraser", isSelected: state.tool == .erase) { state.toggle(.erase) }
            BarButton(title: "Clear", icon: "trash") { state.clearCanvas() }
            BarButton(title: "Opacity", icon: "circle.lefthalf.filled", isSelected: state.isOpacityOpen) {
                state.isOpacityOpen.toggle()
            }
            Divider().frame(height: 24)
            BarButton(title: "Debug", icon: state.screenshotSaved ? "checkmark" : "ladybug") {
                Task { await state.saveDebugScreenshot() }
            }
            BarButton(title: "Stop", icon: "stop.fill", tint: .red) { state.stop() }
        }
    }
}

private struct ColorButton: View {
    let color: PenColor
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(nsColor: color.color))
                .stroke(.gray.opacity(0.5), lineWidth: 0.5)
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay { if isSelected { Circle().stroke(.primary, lineWidth: 1.5) } }
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(color.rawValue.capitalized)
        .accessibilityLabel(color.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct OpacitySlider: View {
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 8) {
            // Not down to 0, or drawings would seem to be gone.
            Slider(value: $value, in: 0.1...1)
                .controlSize(.small)
                .frame(width: 190)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { BarHover.shared.undraggable = $0 }
                .onDisappear { BarHover.shared.undraggable = .null }
                .accessibilityLabel("Opacity")
            Text(value, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: 11).monospacedDigit())
                .frame(width: 34, alignment: .trailing)
        }
        .frame(height: 26)
    }
}

/// An icon that grows a little while the pointer is right on it. Its name is a tooltip.
struct BarButton: View {
    let title: String
    let icon: String
    var size: CGFloat = 15
    var tint: Color = .primary
    var isSelected = false
    let action: () -> Void

    @EnvironmentObject private var hover: BarHover

    var body: some View {
        let hovered = hover.button == title
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .scaleEffect(hovered ? 1.2 : 1)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .foregroundStyle(isSelected ? .blue : tint)
                .frame(width: 30, height: 31)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .hoverTarget(title, in: hover)
    }
}

extension View {
    /// Tells the panel where a button is, for as long as it is showing.
    func hoverTarget(_ name: String, in hover: BarHover) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hover.frames[name] = $0 }
            .onDisappear { hover.frames[name] = nil }
    }
}

/// Liquid Glass on macOS 26 and later, a blurred material before that.
struct GlassBackground: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            // Dark glass turns light gray over a white window, which hides the white icons. This is about
            // the gray it has over a dark window, so it only shows over bright ones.
            content
                .background(Color(white: 0.2).opacity(colorScheme == .dark ? 0.8 : 0), in: shape)
                .glassEffect(.regular, in: shape)
                // With the keyboard, glass glows past its shape, which shows as square corners.
                .clipShape(shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}
