import AppKit
import Combine
import SwiftUI

/// Owns the panel that asks the user to let an agent session in.
@MainActor
final class AccessController {
    static let shared = AccessController()

    private(set) var panel: FloatingPanel?
    private var subscription: AnyCancellable?

    func start() {
        let access = Access.shared
        subscription = access.$requests
            .combineLatest(access.$isPicking)
            // The share picker needs the space.
            .map { requests, isPicking in isPicking ? nil : requests.first?.session }
            .removeDuplicates()
            // @Published fires before the value is set; wait so the prompt sees the new value.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] session in
                if session == nil { self?.panel?.orderOut(nil) } else { self?.show() }
            }
    }

    private func show() {
        let panel = self.panel ?? FloatingPanel(content: AccessView(), hover: .access, idleAlpha: 1)
        self.panel = panel
        Access.shared.promptShown = Date()
        // On the screen the user is working on, a bit above the middle like other alerts.
        if !panel.isVisible, let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(
                x: screen.midX - panel.frame.width / 2, y: screen.minY + screen.height * 0.65 - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        panel.updateHover()
    }
}

struct AccessView: View {
    @ObservedObject private var access = Access.shared
    @ObservedObject private var state = AppState.shared

    var body: some View {
        // Empty only while the panel is closed.
        let requester = access.requests.first?.requester
        VStack(spacing: 14) {
            VStack(spacing: 3) {
                Text("\(requester?.name ?? " ") wants to use Helping Hand.")
                    .font(.system(size: 14, weight: .semibold))
                if let place = requester?.place {
                    Text(place).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let current = state.current {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        PromptButton(title: "Share \(current.title)", id: "Allow", isMain: true) { access.allow() }
                        PromptButton(title: "Share something else", id: "Other") { access.pick() }
                            .fixedSize()
                    }
                    PromptButton(title: "Deny", id: "Deny") { access.deny() }
                }
            } else {
                HStack(spacing: 8) {
                    PromptButton(title: "Allow", id: "Allow", isMain: true) { access.pick() }
                    PromptButton(title: "Deny", id: "Deny") { access.deny() }
                }
            }
        }
        .frame(width: state.current == nil ? 330 : 420)
        .padding(16)
        .modifier(GlassBackground())
        .fixedSize()
    }
}

private struct PromptButton: View {
    let title: String
    let id: String
    var isMain = false
    let action: () -> Void

    @EnvironmentObject private var hover: BarHover

    var body: some View {
        let hovered = hover.button == id
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isMain ? .white : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(isMain ? Color.blue.opacity(hovered ? 1 : 0.8) : .primary.opacity(hovered ? 0.22 : 0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .hoverTarget(id, in: hover)
    }
}
