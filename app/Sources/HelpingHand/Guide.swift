import Foundation

/// The step by step guidance Claude is giving, if any. Claude sends one step at a time and waits.
/// The user does it and clicks Next, and Claude checks the screen before it sends the next one.
@MainActor
final class Guide: ObservableObject {
    static let shared = Guide()

    enum Answer { case done, stuck }

    enum Phase {
        /// Claude is writing the first step.
        case starting
        /// The user is doing the current step.
        case waiting
        /// Claude is looking at how the step went, or explaining it another way.
        case checking, explaining
        case finished(String)
    }

    struct Session {
        let title: String
        /// The steps so far, as shown to the user. The last one is the current one.
        var steps: [String] = []
        /// What Claude expects to come after it, in brief.
        var upcoming: [String]
        var phase = Phase.starting
        /// The current step is another try at the one before.
        var isCorrection = false
        /// The earlier step the user went back to, if any.
        var viewed: Int?

        /// What to show. While Claude checks a step, that is already the next one, in brief.
        var instruction: String {
            if let viewed { return steps[viewed] }
            switch phase {
            case .waiting, .explaining: return steps.last ?? ""
            case .starting, .checking: return upcoming.first ?? "That should be it!"
            case .finished(let message): return message
            }
        }

        var number: Int {
            if let viewed { return viewed + 1 }
            switch phase {
            case .starting, .checking: return min(steps.count + 1, count)
            case .waiting, .explaining, .finished: return steps.count
            }
        }

        var count: Int { steps.count + upcoming.count }
        var isWaiting: Bool { if case .waiting = phase { true } else { false } }
        var isFinished: Bool { if case .finished = phase { true } else { false } }
        var isLast: Bool { viewed == nil && upcoming.isEmpty }
        var canGoBack: Bool { isWaiting && (viewed ?? steps.count - 1) > 0 }
    }

    /// After this long, Claude has probably stopped, or asked something in the chat.
    private static let slowAfter = Duration.seconds(45)
    private static let closesAfter = Duration.seconds(10)

    @Published private(set) var session: Session?
    @Published private(set) var isSlow = false
    /// Which call to `wait_for_user` gets the answer: the latest.
    private(set) var wait = 0
    private(set) var stepShown = Date.distantPast
    /// Kept until Claude picks it up.
    private(set) var answer: Answer?
    private var timer: Task<Void, Never>?

    // MARK: Claude

    func begin(_ title: String, plan: [String]) {
        AppState.shared.drawings = []
        answer = nil
        session = Session(title: title, upcoming: plan)
        startSlowTimer()
    }

    /// `remaining` is what comes after this step, or nil if the plan still holds.
    func show(_ instruction: String, isCorrection: Bool, remaining: [String]?) {
        guard var new = session else { return }
        var replaces = isCorrection
        if case .explaining = new.phase { replaces = true }
        if replaces, !new.steps.isEmpty {
            new.steps[new.steps.count - 1] = instruction
        } else {
            new.steps.append(instruction)
            new.upcoming = Array(new.upcoming.dropFirst())
        }
        if let remaining { new.upcoming = remaining }
        new.isCorrection = isCorrection
        new.viewed = nil
        new.phase = .waiting
        session = new
        stepShown = Date()
        timer?.cancel()
        isSlow = false
    }

    func startWaiting() -> Int {
        wait += 1
        return wait
    }

    func takeAnswer() -> Answer? {
        defer { answer = nil }
        return answer
    }

    func finish(_ message: String) {
        guard var new = session else { return }
        AppState.shared.drawings = []
        answer = nil
        new.viewed = nil
        new.upcoming = []
        new.phase = .finished(message)
        session = new
        isSlow = false
        startTimer(Self.closesAfter) { $0.session = nil }
    }

    // MARK: User

    func back() {
        guard let session, session.canGoBack else { return }
        self.session?.viewed = (session.viewed ?? session.steps.count - 1) - 1
    }

    /// Returns to a later step, or says the current one is done.
    func next() {
        guard let session, session.isWaiting else { return }
        if let viewed = session.viewed {
            self.session?.viewed = viewed + 1 < session.steps.count - 1 ? viewed + 1 : nil
        } else {
            AppState.shared.drawings = [] // They belong to the step that is done.
            reply(.done, .checking)
        }
    }

    func askForHelp() {
        guard let session, session.isWaiting, session.viewed == nil else { return }
        reply(.stuck, .explaining)
    }

    func close() {
        guard let session else { return }
        if !session.isFinished { AppState.shared.drawings = [] }
        timer?.cancel()
        isSlow = false
        answer = nil
        self.session = nil
    }

    private func reply(_ answer: Answer, _ phase: Phase) {
        self.answer = answer
        session?.phase = phase
        session?.isCorrection = false
        startSlowTimer()
    }

    private func startSlowTimer() {
        isSlow = false
        startTimer(Self.slowAfter) { $0.isSlow = true }
    }

    private func startTimer(_ duration: Duration, then: @escaping @MainActor (Guide) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled, let self { then(self) }
        }
    }
}
