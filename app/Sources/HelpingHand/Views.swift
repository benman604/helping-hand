import SwiftUI

/// Which bar button is under the pointer. Fed by `FloatingPanel`.
@MainActor
final class BarHover: ObservableObject {
    static let shared = BarHover()

    @Published private(set) var button: String?
    var frames: [String: CGRect] = [:]

    func update(_ point: CGPoint?) {
        let hit = point.flatMap { point in frames.first { $0.value.contains(point) }?.key }
        if hit != button { button = hit }
    }
}

struct FloatingBar: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        // The gaps between buttons are deliberate: they are calm places to grab and drag.
        HStack(spacing: 14) {
            BarButton(title: "Draw", icon: "highlighter", isSelected: state.tool == .draw) { state.toggle(.draw) }
            BarButton(title: "Eraser", icon: "eraser", isSelected: state.tool == .erase) { state.toggle(.erase) }
            BarButton(title: "Clear", icon: "trash") { state.clearCanvas() }
            // A placeholder for now.
            BarButton(title: "Opacity", icon: "circle.lefthalf.filled") {}
            Divider().frame(height: 24)
            BarButton(title: "Debug", icon: state.screenshotSaved ? "checkmark" : "ladybug") {
                Task { await state.saveDebugScreenshot() }
            }
            BarButton(title: "Stop", icon: "stop.fill", tint: .red) { state.stop() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(GlassBackground())
        .fixedSize()
    }
}

/// An icon that grows a little while the pointer is right on it. Its name is a tooltip.
private struct BarButton: View {
    let title: String
    let icon: String
    var tint: Color = .primary
    var isSelected = false
    let action: () -> Void

    @ObservedObject private var hover = BarHover.shared

    var body: some View {
        let hovered = hover.button == title
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15))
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
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hover.frames[title] = $0 }
    }
}

/// Liquid Glass on macOS 26 and later, a blurred material before that.
private struct GlassBackground: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}
