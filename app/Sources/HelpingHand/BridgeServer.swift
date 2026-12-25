import Foundation
import HelpingHandBridge

/// Answers requests from the MCP server.
enum BridgeServer {
    static func start() {
        do {
            try BridgeSocket.listen { request in
                switch request {
                case .lookAtScreen: await lookAtScreen()
                }
            }
        } catch {
            NSLog("Could not start the MCP bridge: \(error)")
        }
    }

    @MainActor
    private static func lookAtScreen() async -> BridgeResponse {
        guard let item = AppState.shared.current else {
            return .failure("""
                Nothing is being shared. Ask the user to click the hand icon in the menu bar, choose Share, \
                and pick a window or screen. Only they can do this.
                """)
        }
        do {
            let reply = try await Screenshot.reply(for: item)
            // The user may have stopped or switched while the frame was being grabbed.
            guard AppState.shared.current?.id == item.id else {
                return .failure("The user stopped or changed what they are sharing. Call look_at_screen again.")
            }
            return .screenshot(reply)
        } catch {
            return .failure("Could not capture \"\(item.title)\": \(error.localizedDescription)")
        }
    }
}
