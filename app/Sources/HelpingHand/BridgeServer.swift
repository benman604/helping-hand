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
            try BridgeSocket.listen(onClose: { session in
                Task { @MainActor in Access.shared.sessionClosed(session) }
            }) { call, session in
                do {
                    if let answer = try await checkAccess(call, session) { return answer }
                    switch call.request {
                    case .withdraw: return .text("")
                    case .lookAtScreen(let request): return .picture(try await look(request))
                    case .drawOnScreen(let request): return .picture(try await draw(request))
                    case .beginGuidance(let request): return .text(try await begin(request))
                    case .showStep(let request): return try await show(request)
                    case .checkAnswer(let wait): return await checkAnswer(wait)
                    case .endGuidance(let request): return await end(request)
                    }
                } catch let refusal as Refusal {
                    return .failure(refusal.message)
                } catch let failure as Aim.Failure {
                    return .failure(failure.message)
                } catch Screenshot.Failure.shareExpired {
                    // The call is sent again, which then asks the user.
                    if case .lookAtScreen = call.request { return .asking }
                    return .failure(shareExpired)
                } catch {
                    return .failure("Could not capture the screen: \(error.localizedDescription)")
                }
            }
        } catch {
            NSLog("Could not start the MCP bridge: \(error)")
        }
    }

    // MARK: Access

    /// What to answer a session that the user hasn't let in, or nil if they have. Only looking asks them:
    /// it comes first anyway, and stopping in the middle of a step shouldn't bring up a prompt.
    @MainActor
    private static func checkAccess(_ call: BridgeCall, _ session: BridgeSession) throws -> BridgeResponse? {
        let access = Access.shared
        if case .withdraw = call.request { access.withdraw(session) }
        if access.isAllowed(session) { return nil }
        switch call.request {
        case .withdraw:
            return nil
        case .lookAtScreen:
            switch access.ask(call, session) {
            case .allowed: return nil
            case .undecided: return .asking
            case .denied: throw Refusal(message: """
                The user said no, so you can't see or draw on their screen. Go on without it, \
                and don't ask again unless they want you to.
                """)
            }
        case .drawOnScreen, .beginGuidance:
            throw Refusal(message: """
                The user hasn't let you in, or has stopped sharing. Call look_at_screen first, which asks them. \
                If they just stopped sharing, only do that if they want you to go on.
                """)
        case .showStep, .checkAnswer, .endGuidance:
            return .text(noGuide)
        }
    }

    private static let shareExpired = """
        macOS ended the sharing after a while without use, not the user. Call look_at_screen, which asks them to share again. \
        If a step guide was open, it closed too: then call begin_guidance again with the steps that are left.
        """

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
        let (now, targets) = try await place(request.shapes, from: request.image, keep: request.keep == true)

        // Show Claude what it marked, so it can fix a miss.
        let drawings = AppState.shared.drawings, strokes = AppState.shared.strokes
        let marked = targets.dropFirst().reduce(targets[0].mark.frame) { $0.union($1.mark.frame) }.insetBy(dx: -70, dy: -70)
        // The notes may be further away.
        let area = drawings.suffix(targets.count).compactMap(\.label).reduce(marked) { $0.union($1.bubble.insetBy(dx: -10, dy: -10)) }
        let closeUp = Look(now, closeUpOf: area, longestSide: 800)
        let image = try closeUp.picture { _ in
            for drawing in drawings { drawing.draw(in: now.bounds) }
            for stroke in strokes { stroke.draw() }
        }
        var lines = targets.enumerated().map { "Shape \($0 + 1): \($1.explanation)." }
        lines.append("Check the result in this close-up. If a shape is off, draw again. Don't take positions from this image.")
        return try PictureReply(image, text: lines.joined(separator: "\n"))
    }

    /// Puts shapes on the canvas, measured in an earlier image.
    @MainActor
    private static func place(
        _ shapes: [DrawRequest.Shape], from image: Int, keep: Bool
    ) async throws -> (now: Screenshot, targets: [Aim.Target]) {
        let item = try sharedItem()
        if case .unknown = item.id { throw Refusal(message: "Drawing doesn't work on what is being shared. Ask the user to share a window or screen.") }
        guard !shapes.isEmpty else { throw Refusal(message: "Give at least one shape to draw.") }
        let now = try await Screenshot.take(of: item)
        let earlier = try earlierLook(image, now: now)

        let targets = try Aim.resolve(shapes, from: earlier, now: now)
        try checkStillShared(item)
        let new = zip(shapes, targets).map { Element(mark: $1.mark, note: $0.note, color: $0.color ?? .pink, isDashed: $0.dashed ?? false, step: $0.step) }
        let state = AppState.shared
        state.show((keep ? state.drawings : []) + new, on: now)
        return (now, targets)
    }

    // MARK: Guidance

    private static let noGuide = """
        No step guide is open. If you had opened one, the user has closed it: stop guiding, \
        and don't start again unless they ask.
        """
    /// Claude shouldn't keep waiting for someone who left.
    private static let longestStep: TimeInterval = 20 * 60

    @MainActor
    private static func begin(_ request: BeginRequest) throws -> String {
        _ = try sharedItem()
        guard !request.plan.isEmpty else { throw Refusal(message: "Give a `plan` with at least one step.") }
        Guide.shared.begin(request.title, plan: request.plan)
        return "The step guide is open and shows the first step in brief. Now call wait_for_user with that step in full."
    }

    @MainActor
    private static func show(_ request: StepRequest) async throws -> BridgeResponse {
        let guide = Guide.shared
        guard let session = guide.session, session.isOpenForClaude else { return .text(noGuide) }
        // The user was faster. Claude should see that first, since the new step may not fit anymore.
        let instruction = request.instruction.flatMap { $0.isEmpty ? nil : $0 }
        let reply = request.reply.flatMap { $0.isEmpty ? nil : $0 }
        let isBare = instruction == nil && reply == nil
        if guide.answer != nil {
            if !isBare { guide.holdBack() }
            return .waiting(guide.startWaiting())
        }

        if instruction == nil, !session.isWaiting, !session.isAnswering {
            throw Refusal(message: "The user is waiting for the next step. Give the `instruction` to show, or call end_guidance.")
        }
        if isBare {
            guard session.isWaiting else {
                throw Refusal(message: "The user is waiting for an answer to what they wrote. Give a `reply`, an `instruction`, or both.")
            }
            guard Date().timeIntervalSince(guide.stepShown) < longestStep else {
                return .text("""
                    The user has been on this step for a long time, so stop waiting and end your turn. The step guide stays open. \
                    When they write to you again, call wait_for_user without arguments to go on.
                    """)
            }
            return .waiting(guide.startWaiting())
        }

        if instruction != nil || request.shapes != nil {
            // Or else the user would see a number without its counterpart.
            let marked = Instruction(instruction ?? session.steps.last ?? "").steps
            let drawn = Set(request.shapes.map { $0.compactMap(\.step) } ?? AppState.shared.drawings.compactMap(\.step))
            guard marked == drawn else {
                throw Refusal(message: """
                    The numbers don't match, so nothing was shown. The instruction marks \(list(marked)), \
                    but the shapes on screen would have `step` \(list(drawn)). Send it again with a shape for each \
                    [action](number) and the other way around, or `shapes`: [] to remove the old ones.
                    """)
            }
        }
        if let shapes = request.shapes, !shapes.isEmpty {
            guard let image = request.image else {
                throw Refusal(message: "Give `image` too: the number of the image that `shapes` are measured in.")
            }
            _ = try await place(shapes, from: image, keep: false)
        } else if request.shapes != nil {
            AppState.shared.drawings = []
        }
        // The user may have closed the guide, clicked or written something in the meantime.
        guard guide.session != nil, guide.answer == nil else {
            AppState.shared.drawings = []
            guide.holdBack()
            return guide.session == nil ? .text(noGuide) : .waiting(guide.startWaiting())
        }
        guide.show(instruction, reply: reply, isCorrection: request.correction == true, remaining: request.remaining)
        return .waiting(guide.startWaiting())
    }

    private static func list(_ numbers: Set<Int>) -> String {
        numbers.isEmpty ? "none" : numbers.sorted().map(String.init).joined(separator: ", ")
    }

    @MainActor
    private static func checkAnswer(_ wait: Int) async -> BridgeResponse {
        let guide = Guide.shared
        guard let session = guide.session, session.isOpenForClaude else { return .text(noGuide) }
        guard wait == guide.wait else { return .text("A later call to wait_for_user took over from this one.") }
        guard let answer = guide.takeAnswer() else { return .waiting(wait) }
        return await deliver(answer, in: session)
    }

    /// Tells Claude what the user did or wrote, with a new image.
    @MainActor
    private static func deliver(_ answer: Guide.Answer, in session: Guide.Session) async -> BridgeResponse {
        let guide = Guide.shared
        let step = session.steps.last ?? ""
        var lines: [String] = []
        if answer.heldSomethingBack {
            lines.append("What you just sent was not shown, because the user was faster. Send it again if it still fits.")
        }
        if answer.isDone {
            let next = session.upcoming.first.map {
                "If it did, send the next step (\"\($0)\"), or skip what they already did. If the whole task is done, call end_guidance."
            } ?? "This was the last planned step, so if the whole task is done, call end_guidance."
            lines.append("""
                The user says they did this step: "\(step)". Check in the image whether it worked. \(next) \
                If it didn't work, send what to do instead, with `correction`. They can't go on until you answer, so be quick.
                """)
        }
        if !answer.messages.isEmpty {
            for message in answer.messages {
                let place = message.viewed.map { ", while looking back at the step \"\($0)\"" } ?? ""
                lines.append("The user wrote in the step guide\(place): \"\(message.text)\"")
            }
            if session.isAnswering {
                lines.append("""
                    They are still on this step: "\(step)". Call wait_for_user with a `reply`. Alone, it keeps the step and its drawings. \
                    To explain the step better or do something else instead, also give an `instruction`, which replaces the step, \
                    with new `shapes` (or [] to remove the old ones), and `remaining` if the plan changes. They are waiting, so be quick.
                    """)
            } else {
                lines.append("""
                    Call wait_for_user with a `reply` and the `instruction` for the next step, and `remaining` if this changes the plan. \
                    They are waiting, so be quick.
                    """)
            }
        }
        let text = lines.joined(separator: "\n")

        do {
            let picture = try await look(LookRequest())
            guard guide.session != nil else { return .text(noGuide) }
            return .picture(PictureReply(text: text + "\n" + picture.text, image: picture.image, mimeType: picture.mimeType))
        } catch Screenshot.Failure.shareExpired {
            return .text("""
                \(text)
                There is no image, and the step guide is closed. \(shareExpired)
                """)
        } catch {
            guard guide.session != nil else { return .text(noGuide) }
            let reason = (error as? Refusal)?.message ?? error.localizedDescription
            return .text(text + "\nTaking the screenshot failed, so call look_at_screen first. (\(reason))")
        }
    }

    @MainActor
    private static func end(_ request: EndRequest) async -> BridgeResponse {
        let guide = Guide.shared
        guard let session = guide.session, session.isOpenForClaude else { return .text(noGuide) }
        // The user wants something else first.
        if guide.answer?.messages.isEmpty == false {
            guide.holdBack()
            if let answer = guide.takeAnswer() { return await deliver(answer, in: session) }
        }
        guide.finish(request.message ?? "All done!")
        return .text("The step guide shows your message and closes by itself. The user is still sharing.")
    }

    // MARK: Checks

    @MainActor
    private static func sharedItem() throws -> SharedItem {
        guard let item = AppState.shared.current else {
            throw Refusal(message: """
                The user stopped sharing. If they want you to go on, call look_at_screen, which asks them \
                what to share.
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
