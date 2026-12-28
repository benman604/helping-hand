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
                if isOpen { self?.show() } else { self?.panel?.orderOut(nil) }
            }
    }

    private func show() {
        if panel == nil {
            // Always solid, since it is there to be read.
            let new = FloatingPanel(content: GuideView(), hover: .guide, idleAlpha: 1)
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

    var body: some View {
        // Empty only while the panel is closed.
        let session = guide.session ?? Guide.Session(title: " ", upcoming: [" "])
        VStack(alignment: .leading, spacing: 8) {
            header(session)
            VStack(alignment: .leading, spacing: 3) {
                if session.isCorrection && session.viewed == nil && !session.isFinished {
                    Text("Not quite yet").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                }
                Text(formatted(session.instruction))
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

    private func controls(_ session: Guide.Session) -> some View {
        HStack(spacing: 6) {
            if session.isWaiting {
                BarButton(title: "Previous step", icon: "chevron.left", size: 13) { guide.back() }
                    .disabled(!session.canGoBack)
                    .opacity(session.canGoBack ? 1 : 0.3)
                    .padding(.leading, -9)
                Spacer()
                if session.viewed == nil {
                    BarButton(title: "I'm stuck", icon: "questionmark.circle") { guide.askForHelp() }
                }
                NextButton(title: session.isLast ? "Done" : "Next") { guide.next() }
            } else {
                ProgressView().controlSize(.small)
                Text(status(session)).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .frame(height: 31)
    }

    private func status(_ session: Guide.Session) -> String {
        if guide.isSlow { return "Still waiting. Claude may need you in the chat." }
        switch session.phase {
        case .starting: return "Getting ready…"
        case .explaining: return "Finding another way to explain…"
        default: return "Checking your last step…"
        }
    }

    /// Claude may use bold and code.
    private func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// The only button with a color, since it is the one that tells Claude to go on.
private struct NextButton: View {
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
                .background(.blue.opacity(hover.button == "Next" ? 1 : 0.8), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverTarget("Next", in: hover)
    }
}
