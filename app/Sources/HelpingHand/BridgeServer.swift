import Foundation
import HelpingHandBridge

/// Answers requests from the MCP server.
enum BridgeServer {
    private struct Refusal: Error {
        /// A message Claude can act on.
        let message: String
    }

    static func start() {
        do {
            try BridgeSocket.listen { request in
                do {
                    switch request {
                    case .lookAtScreen(let request): return .picture(try await look(request))
                    case .drawOnScreen(let request): return .picture(try await draw(request))
                    }
                } catch let refusal as Refusal {
                    return .failure(refusal.message)
                } catch let failure as Aim.Failure {
                    return .failure(failure.message)
                } catch {
                    return .failure("Could not capture the screen: \(error.localizedDescription)")
                }
            }
        } catch {
            NSLog("Could not start the MCP bridge: \(error)")
        }
    }

    // MARK: Looking

    @MainActor
    private static func look(_ request: LookRequest) async throws -> PictureReply {
        let item = try sharedItem()
        let screenshot = try await Screenshot.take(of: item)
        var look = Look(whole: screenshot)
        if let corners = request.area {
            guard let id = request.image else { throw Refusal(message: "Give `image` too: the number of the image that `area` is measured in.") }
            let earlier = try earlierLook(id, now: screenshot)
            guard let area = earlier.frame(corners) else {
                throw Refusal(message: "`area` has to be [left, top, right, bottom] in pixels, inside image \(id).")
            }
            look = Look(screenshot, closeUpOf: area)
        }

        let strokes = AppState.shared.strokes
        let image = try look.picture { _ in for stroke in strokes { stroke.draw() } }
        try checkStillShared(item)
        let id = Looks.add(look)
        let kind = request.area == nil ? "" : "close-up of "
        let colors = PenColor.allCases.filter { color in strokes.contains { $0.color == color } }.map(\.rawValue)
        let hint = strokes.isEmpty ? "" : " The user drew on top of it by hand, in \(colors.joined(separator: " and "))."
        return try PictureReply(image, text: "Image \(id): \(kind)\"\(item.title)\" (\(image.width) × \(image.height) px).\(hint)")
    }

    // MARK: Drawing

    @MainActor
    private static func draw(_ request: DrawRequest) async throws -> PictureReply {
        let item = try sharedItem()
        if case .unknown = item.id { throw Refusal(message: "Drawing doesn't work on what is being shared. Ask the user to share a window or screen.") }
        guard !request.shapes.isEmpty else { throw Refusal(message: "Give at least one shape to draw.") }
        let now = try await Screenshot.take(of: item)
        let earlier = try earlierLook(request.image, now: now)

        let targets = try Aim.resolve(request.shapes, from: earlier, now: now)
        try checkStillShared(item)
        let new = zip(request.shapes, targets).map { Element(mark: $1.mark, note: $0.note, color: $0.color ?? .pink, isDashed: $0.dashed ?? false) }
        let state = AppState.shared
        state.drawings = (request.keep == true ? state.drawings : []) + [Drawing(elements: new)]

        // Show Claude what it marked, so it can fix a miss.
        let area = targets.dropFirst().reduce(targets[0].mark.frame) { $0.union($1.mark.frame) }.insetBy(dx: -70, dy: -70)
        let closeUp = Look(now, closeUpOf: area, longestSide: 800)
        let drawings = state.drawings, strokes = state.strokes
        let image = try closeUp.picture { _ in
            for drawing in drawings { drawing.draw(in: now.bounds) }
            for stroke in strokes { stroke.draw() }
        }
        var lines = targets.enumerated().map { "Shape \($0 + 1): \($1.explanation)." }
        lines.append("Check the result in this close-up. If a shape is off, draw again. Don't take positions from this image.")
        return try PictureReply(image, text: lines.joined(separator: "\n"))
    }

    // MARK: Checks

    @MainActor
    private static func sharedItem() throws -> SharedItem {
        guard let item = AppState.shared.current else {
            throw Refusal(message: """
                Nothing is being shared. Ask the user to click the hand icon in the menu bar, choose Share, \
                and pick a window or screen. Only they can do this.
                """)
        }
        return item
    }

    /// The user may have stopped or switched while we were busy.
    @MainActor
    private static func checkStillShared(_ item: SharedItem) throws {
        guard AppState.shared.current?.id == item.id else {
            throw Refusal(message: "The user stopped or changed what they are sharing. Call look_at_screen again.")
        }
    }

    @MainActor
    private static func earlierLook(_ id: Int, now: Screenshot) throws -> Look {
        guard let look = Looks[id], look.screenshot.source == now.source else {
            throw Refusal(message: "Image \(id) is not available anymore. Call look_at_screen again and use the new image's number.")
        }
        guard look.screenshot.size == now.size else {
            throw Refusal(message: "The window was resized since image \(id). Call look_at_screen again.")
        }
        return look
    }
}
