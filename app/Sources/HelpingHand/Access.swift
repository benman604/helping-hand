import AppKit
import Combine
import HelpingHandBridge

/// Which agent sessions the user has let in, and which ones are asking. A session gets nothing until
/// the user allows it, and has to ask again once sharing stops or its connection closes.
@MainActor
final class Access: ObservableObject {
    static let shared = Access()

    struct Request {
        let session: BridgeSession
        let requester: Requester
        /// The tool calls waiting for the answer.
        var calls: Set<Int>
    }

    /// The prompt can pop up right where the user is about to click.
    private static let clickDelay: TimeInterval = 0.5

    /// The prompt is about the first one.
    @Published private(set) var requests: [Request] = []
    /// The user is choosing what to share for the first request, so the prompt is out of the way.
    @Published private(set) var isPicking = false
    /// When the current prompt appeared.
    var promptShown = Date.distantPast

    private var allowed: Set<Int> = []
    /// The calls the user said no to. A later call asks again.
    private var denied: [Int: Set<Int>] = [:]

    // MARK: Agents

    enum Answer { case allowed, denied, undecided }

    func isAllowed(_ session: BridgeSession) -> Bool { allowed.contains(session.id) }

    /// Asks the user, unless they already answered this call.
    func ask(_ call: BridgeCall, _ session: BridgeSession) -> Answer {
        if isAllowed(session) { return .allowed }
        if denied[session.id]?.contains(call.id) == true { return .denied }
        if let index = requests.firstIndex(where: { $0.session == session }) {
            // Repeated several times a second. Assigning publishes, even if it stays the same.
            if !requests[index].calls.contains(call.id) { requests[index].calls.insert(call.id) }
        } else {
            requests.append(Request(session: session, requester: Requester(call.agent, process: session.process), calls: [call.id]))
        }
        return .undecided
    }

    func withdraw(_ session: BridgeSession) {
        guard let index = requests.firstIndex(where: { $0.session == session }) else { return }
        if index == 0 { isPicking = false }
        requests.remove(at: index)
    }

    func sessionClosed(_ session: BridgeSession) {
        withdraw(session)
        allowed.remove(session.id)
        denied[session.id] = nil
    }

    // MARK: User

    /// Lets the first request into what is being shared.
    func allow() {
        guard isClickMeant, AppState.shared.current != nil, let request = requests.first else { return }
        requests.removeFirst()
        allowed.insert(request.session.id)
    }

    /// Lets the first request in once the user picked something for it.
    func pick() {
        guard isClickMeant, !requests.isEmpty else { return }
        isPicking = true
        SharePicker.shared.present()
    }

    func deny() {
        guard isClickMeant, let request = requests.first else { return }
        requests.removeFirst()
        denied[request.session.id] = request.calls
    }

    private var isClickMeant: Bool { Date().timeIntervalSince(promptShown) > Self.clickDelay }

    // MARK: Sharing

    /// The user picked something in the share picker, for a request or from the menu.
    func picked(_ item: SharedItem) {
        guard isPicking, let request = requests.first else { return AppState.shared.share(item) }
        // It was picked for this session, so the others don't get to see it.
        Guide.shared.close()
        allowed = [request.session.id]
        AppState.shared.share(item)
        isPicking = false
        requests.removeFirst()
    }

    /// Back to the prompt, if the picker was opened from there.
    func pickerClosed() { isPicking = false }

    func sharingStopped() { allowed = [] }
}

/// Who is asking, for the prompt.
struct Requester {
    let name: String
    /// Where it runs, to tell sessions apart. Unlike the name, this comes from the system.
    let place: String?

    init(_ agent: String?, process: pid_t) {
        name = Self.displayName(agent)
        let app = Self.app(running: process)
        let folder = Self.folder(of: process)
        place = [app == name ? nil : app, folder].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }

    /// "claude-code" is how Claude Code introduces itself.
    static func displayName(_ agent: String?) -> String {
        // It is in the middle of a question to the user, so it has to stay a short name.
        let words = (agent ?? "").components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters).union(["-", "_"]))
            .filter { !$0.isEmpty }
        let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        if name.isEmpty { return "An unknown app" }
        return name.count > 30 ? name.prefix(29) + "…" : name
    }

    /// The app the process was started from, such as a terminal or an editor.
    private static func app(running process: pid_t) -> String? {
        var process = process
        for _ in 0..<20 where process > 1 {
            if let app = NSRunningApplication(processIdentifier: process), app.activationPolicy == .regular { return app.localizedName }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            process = pid_t(info.pbi_ppid)
        }
        return nil
    }

    /// The name of the project folder, for agents that work in one.
    private static func folder(of process: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(process, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty || path == "/" || path == NSHomeDirectory() ? nil : (path as NSString).lastPathComponent
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
