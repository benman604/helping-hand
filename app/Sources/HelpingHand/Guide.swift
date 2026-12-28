import Foundation

/// The step by step guidance Claude is giving, if any. Claude sends one step at a time and waits.
/// The user does it and clicks Next, and Claude checks the screen before it sends the next one.
/// The user can also write to Claude at any point.
@MainActor
final class Guide: ObservableObject {
    static let shared = Guide()

    /// What Claude hasn't heard yet.
    struct Answer {
        struct Message {
            let text: String
            /// The earlier step the user was looking at, if any.
            let viewed: String?
        }

        var isDone = false
        var messages: [Message] = []
        /// Claude sent something in the meantime, which wasn't shown because it hadn't heard this.
        var heldSomethingBack = false
    }

    enum Phase {
        /// Claude is writing the first step.
        case starting
        /// The user is doing the current step.
        case waiting
        /// Claude is looking at how the step went.
        case checking
        /// Claude is reading what the user wrote during the current step.
        case answering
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
        /// What the user wrote last, until Claude moves on from it.
        var question: String?
        var reply: String?
        /// Opened by the Debug button, so Claude has nothing to do with it.
        var isSample = false

        /// What to show. While Claude checks a step, that is already the next one, in brief.
        var instruction: String {
            if let viewed { return steps[viewed] }
            switch phase {
            case .waiting, .answering: return steps.last ?? ""
            case .starting, .checking: return upcoming.first ?? "That should be it!"
            case .finished(let message): return message
            }
        }

        var number: Int {
            if let viewed { return viewed + 1 }
            switch phase {
            case .starting, .checking: return min(steps.count + 1, count)
            case .waiting, .answering, .finished: return steps.count
            }
        }

        var count: Int { steps.count + upcoming.count }
        var isWaiting: Bool { if case .waiting = phase { true } else { false } }
        var isAnswering: Bool { if case .answering = phase { true } else { false } }
        var isFinished: Bool { if case .finished = phase { true } else { false } }
        var isOpenForClaude: Bool { !isFinished && !isSample }
        var isLast: Bool { viewed == nil && upcoming.isEmpty }
        var canGoBack: Bool { isWaiting && (viewed ?? steps.count - 1) > 0 }
    }

    /// After this long, Claude has probably stopped, or asked something in the chat.
    private static let slowAfter = Duration.seconds(45)
    private static let closesAfter = Duration.seconds(10)

    @Published private(set) var session: Session?
    @Published private(set) var isSlow = false
    /// What the user is writing.
    @Published var draft = ""
    /// Which call to `wait_for_user` gets the answer: the latest.
    private(set) var wait = 0
    private(set) var stepShown = Date.distantPast
    /// Kept until Claude picks it up.
    private(set) var answer: Answer?
    private var timer: Task<Void, Never>?

    // MARK: Claude

    func begin(_ title: String, plan: [String]) {
        AppState.shared.drawings = []
        // Claude may start over before it heard what the user wrote.
        let unheard = answer?.messages ?? []
        answer = unheard.isEmpty ? nil : Answer(messages: unheard)
        session = Session(title: title, upcoming: plan, question: unheard.last?.text)
        startSlowTimer()
    }

    /// Without an instruction, the current step stays. `remaining` is what comes after the step,
    /// or nil if the plan still holds.
    func show(_ instruction: String?, reply: String?, isCorrection: Bool, remaining: [String]?) {
        guard var new = session else { return }
        if let instruction {
            if isCorrection || new.isAnswering, !new.steps.isEmpty {
                new.steps[new.steps.count - 1] = instruction
            } else {
                new.steps.append(instruction)
                new.upcoming = Array(new.upcoming.dropFirst())
            }
            new.isCorrection = isCorrection
        }
        if let remaining { new.upcoming = remaining }
        new.reply = reply
        if reply == nil { new.question = nil }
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

    /// Call this instead of showing something that Claude sent before it heard the answer.
    func holdBack() { answer?.heldSomethingBack = true }

    func takeAnswer() -> Answer? {
        defer { answer = nil }
        return answer
    }

    func finish(_ message: String) {
        guard var new = session else { return }
        AppState.shared.drawings = []
        answer = nil
        new.viewed = nil
        new.question = nil
        new.reply = nil
        new.upcoming = []
        new.phase = .finished(message)
        session = new
        isSlow = false
        startTimer(Self.closesAfter) { $0.session = nil }
    }

    // MARK: Debug

    /// Not while Claude is guiding.
    func showSample(_ instruction: String) {
        guard session?.isOpenForClaude != true else { return }
        timer?.cancel()
        isSlow = false
        session = Session(title: "Sample", steps: [instruction], upcoming: [], phase: .waiting, isSample: true)
    }

    // MARK: User

    func back() {
        guard let session, session.canGoBack else { return }
        self.session?.viewed = (session.viewed ?? session.steps.count - 1) - 1
    }

    /// Returns to a later step, or says the current one is done.
    func next() {
        guard let session, session.isWaiting else { return }
        if session.isSample { return close() }
        if let viewed = session.viewed {
            self.session?.viewed = viewed + 1 < session.steps.count - 1 ? viewed + 1 : nil
        } else {
            AppState.shared.drawings = [] // They belong to the step that is done.
            answer = Answer(isDone: true)
            self.session?.phase = .checking
            self.session?.isCorrection = false
            self.session?.question = nil
            self.session?.reply = nil
            startSlowTimer()
        }
    }

    /// Sends the draft. If Claude is busy, it hears it before its next step is shown.
    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let session, !session.isFinished, !text.isEmpty else { return }
        draft = ""
        if session.isSample {
            self.session?.question = text
            self.session?.reply = "This is only a sample, so Claude doesn't get this."
            return
        }
        var new = answer ?? Answer()
        new.messages.append(.init(text: text, viewed: session.viewed.map { session.steps[$0] }))
        answer = new
        self.session?.question = text
        self.session?.reply = nil
        self.session?.viewed = nil
        if session.isWaiting { self.session?.phase = .answering }
        startSlowTimer()
    }

    func close() {
        guard let session else { return }
        if !session.isFinished { AppState.shared.drawings = [] }
        timer?.cancel()
        isSlow = false
        answer = nil
        draft = ""
        self.session = nil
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
