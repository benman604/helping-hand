import AppKit
import Combine
import SwiftUI

/// Owns the floating step guide's panel.
@MainActor
final class GuideController {
    static let shared = GuideController()

    private var panel: FloatingPanel?
    private var subscription: AnyCancellable?

    func start() {
        subscription = Guide.shared.$session
            .map { $0 != nil }
            .removeDuplicates()
            // @Published fires before the value is set; wait so the guide sees the new value.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isOpen in
                if isOpen {
                    self?.show()
                } else {
                    self?.panel?.orderOut(nil)
                    BarHover.guide.update(nil)
                }
            }
    }

    private func show() {
        if panel == nil {
            // Always solid, since it is there to be read.
            let new = FloatingPanel(content: GuideView(), hover: .guide, idleAlpha: 1, takesText: true)
            place(new)
            panel = new
        }
        panel?.orderFrontRegardless()
        panel?.updateHover()
    }

    /// Next to the shared window if there is room, or else in its bottom right corner.
    /// After that, it stays where the user drags it.
    private func place(_ panel: NSPanel) {
        guard let primary = NSScreen.screens.first else { return }
        var shared = NSScreen.main?.visibleFrame ?? primary.visibleFrame
        if case .window(let id) = AppState.shared.current?.id, let bounds = windowInfo(id)?[kCGWindowBounds],
           let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary) {
            // Window list coordinates start at the top left of the primary screen.
            shared = CGRect(x: frame.minX, y: primary.frame.height - frame.maxY, width: frame.width, height: frame.height)
        } else if case .display(let id) = AppState.shared.current?.id {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            shared = NSScreen.screens.first { $0.deviceDescription[key] as? CGDirectDisplayID == id }?.visibleFrame ?? shared
        }
        let middle = CGPoint(x: shared.midX, y: shared.midY)
        let screen = (NSScreen.screens.first { $0.frame.contains(middle) } ?? primary).visibleFrame
        let size = panel.frame.size, gap: CGFloat = 16

        var origin = CGPoint(x: shared.maxX - size.width - gap, y: shared.minY + gap)
        if shared.maxX + size.width + gap * 2 <= screen.maxX {
            origin = CGPoint(x: shared.maxX + gap, y: shared.maxY - size.height)
        } else if shared.minX - size.width - gap * 2 >= screen.minX {
            origin = CGPoint(x: shared.minX - gap - size.width, y: shared.maxY - size.height)
        }
        origin.x = min(max(origin.x, screen.minX + gap), screen.maxX - size.width - gap)
        origin.y = min(max(origin.y, screen.minY + gap), screen.maxY - size.height - gap)
        panel.setFrameOrigin(origin)
    }
}

struct GuideView: View {
    @ObservedObject private var guide = Guide.shared
    @ObservedObject private var state = AppState.shared

    var body: some View {
        // Empty only while the panel is closed.
        let session = guide.session ?? Guide.Session(title: " ", upcoming: [" "])
        VStack(alignment: .leading, spacing: 8) {
            header(session)
            if session.viewed == nil, let question = session.question { exchange(question, session.reply) }
            VStack(alignment: .leading, spacing: 3) {
                if let status = status(session) {
                    Text(status).font(.system(size: 11)).foregroundStyle(.secondary)
                } else if session.isCorrection && session.viewed == nil && !session.isFinished {
                    Text("Not quite yet").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                }
                // The canvas shows the shapes of the current step only, and the user may erase some.
                InstructionText(
                    instruction: Instruction(session.instruction),
                    shapes: session.viewed == nil ? Set(state.drawings.compactMap(\.step)) : [])
                    .font(.system(size: 14))
                    .opacity(session.isWaiting || session.isFinished ? 1 : 0.6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !session.isFinished { controls(session) }
        }
        .frame(width: 290, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 8)
        .padding(.bottom, session.isFinished ? 16 : 8)
        .modifier(GlassBackground())
        .fixedSize()
    }

    private func header(_ session: Guide.Session) -> some View {
        HStack(spacing: 6) {
            if session.isFinished { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            Text(session.title).lineLimit(1)
            Spacer(minLength: 8)
            if !session.isFinished {
                // Claude may still change what is left.
                Text("\(session.number) / \(session.isLast ? "" : "~")\(session.count)").monospacedDigit()
            }
            BarButton(title: "Close guide", icon: "xmark", size: 11) { guide.close() }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
    }

    /// What the user wrote, and what Claude said to it.
    private func exchange(_ question: String, _ reply: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(question).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            if let reply {
                InstructionText.plain(reply).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 8)
        .overlay(alignment: .leading) { Capsule().fill(.blue.opacity(0.7)).frame(width: 2) }
    }

    private func controls(_ session: Guide.Session) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            Group {
                if session.isWaiting {
                    BarButton(title: "Previous step", icon: "chevron.left", size: 13) { guide.back() }
                        .disabled(!session.canGoBack)
                        .opacity(session.canGoBack ? 1 : 0.3)
                } else {
                    ProgressView().controlSize(.small).frame(width: 30, height: 31)
                }
            }
            .padding(.leading, -9)
            MessageField(text: $guide.draft) {
                guide.send()
                // The next step may have the user press keys in their app. Not in the middle of the key press.
                DispatchQueue.main.async { (NSApp.keyWindow as? FloatingPanel)?.releaseKeyboard() }
            }
            // Not next to each other, so nobody clicks Next and leaves their message behind.
            let isWriting = !guide.draft.isEmpty
            if isWriting || session.isWaiting {
                MainButton(title: isWriting ? "Send" : session.isLast ? "Done" : "Next") {
                    if isWriting { guide.send() } else { guide.next() }
                }
            }
        }
        .frame(minHeight: 31)
    }

    /// What Claude is doing, if the user is waiting for it.
    private func status(_ session: Guide.Session) -> String? {
        if session.isWaiting || session.isFinished { return nil }
        if guide.isSlow { return "Still waiting. Check the chat to see if your agent needs you." }
        switch session.phase {
        case .starting: return "Getting ready…"
        case .answering: return "Reading your message…"
        default: return "Checking your last step…"
        }
    }
}

/// The only button with a color, since it is the one that tells Claude to go on.
private struct MainButton: View {
    let title: String
    let action: () -> Void

    @EnvironmentObject private var hover: BarHover

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 25)
                .background(.blue.opacity(hover.button == "Main" ? 1 : 0.8), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverTarget("Main", in: hover)
        .padding(.bottom, 3)
    }
}

/// Grows with what is in it. Return sends.
private struct MessageField: View {
    @Binding var text: String
    let send: () -> Void

    var body: some View {
        TextField("Ask or change something", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .lineLimit(1...4)
            .onSubmit(send)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 12.5))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { BarHover.guide.undraggable = $0 }
            .onDisappear { BarHover.guide.undraggable = .null }
            .padding(.vertical, 3)
    }
}
