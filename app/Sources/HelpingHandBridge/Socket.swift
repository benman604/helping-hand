import Foundation

public enum BridgeError: Error {
    /// Nothing is listening: the app isn't running.
    case appNotRunning
    /// The other side closed the connection.
    case closed
    case socket(String)
}

/// The MCP server's end of a Unix socket to the app. It stays open for as long as the agent session,
/// since that is what the user's permission is tied to: whoever else connects has to ask for itself.
/// Carries one request and its response at a time, each with its length in front.
public final class BridgeConnection: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32?

    public init() {}

    deinit { if let fd { close(fd) } }

    /// Blocks until the app answers.
    public func send(_ call: BridgeCall) throws -> BridgeResponse {
        lock.lock()
        defer { lock.unlock() }
        let data = try JSONEncoder().encode(call)
        do {
            let isOld = fd != nil
            do {
                return try exchange(data)
            } catch BridgeError.closed where isOld {
                // The app was restarted since the last call.
                disconnect()
                return try exchange(data)
            }
        } catch {
            disconnect() // A late answer would look like the one to the next call.
            throw error
        }
    }

    private func exchange(_ data: Data) throws -> BridgeResponse {
        let fd = try self.fd ?? BridgeSocket.connect()
        self.fd = fd
        try BridgeSocket.write(data, to: fd)
        return try JSONDecoder().decode(BridgeResponse.self, from: BridgeSocket.read(fd))
    }

    private func disconnect() {
        if let fd { close(fd) }
        fd = nil
    }
}

/// An agent session that is connected to the app.
public struct BridgeSession: Sendable, Hashable {
    public let id: Int
    /// The process at the other end, according to the system.
    public let process: pid_t
}

public enum BridgeSocket {
    private static let maxRequestSize = 64 * 1024

    /// In a folder only this user can open. Tests override it.
    static var path: String {
        ProcessInfo.processInfo.environment["HELPING_HAND_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Application Support/Helping Hand/app.sock"
    }

    // MARK: MCP server side

    fileprivate static func connect() throws -> Int32 {
        let fd = try makeSocket()
        do {
            try limit(SO_RCVTIMEO, to: 60, on: fd) // The first read of a new build is slow.
            try limit(SO_SNDTIMEO, to: 60, on: fd)
            guard try withAddress({ Darwin.connect(fd, $0, $1) }) == 0 else {
                if errno == ENOENT || errno == ECONNREFUSED { throw BridgeError.appNotRunning }
                throw failure("connect")
            }
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    // MARK: App side

    /// Answers requests until the process exits. `onClose` is called when a session is over.
    public static func listen(
        onClose: @escaping @Sendable (BridgeSession) -> Void,
        _ handler: @escaping @Sendable (BridgeCall, BridgeSession) async -> BridgeResponse
    ) throws {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let server = try makeSocket()
        unlink(path) // Left over from the last run.
        guard try withAddress({ bind(server, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              Darwin.listen(server, 8) == 0 else {
            let error = failure("listen")
            close(server)
            throw error
        }

        Thread.detachNewThread {
            var last = 0
            while true {
                let client = accept(server, nil, nil)
                guard client >= 0 else {
                    if errno != EINTR && errno != ECONNABORTED { sleep(1) }
                    continue
                }
                last += 1
                let id = last
                // Mostly waits for the next request, so it gets a thread of its own.
                Thread.detachNewThread {
                    defer { close(client) }
                    guard let session = admit(client, id: id) else { return }
                    serve(client, session, handler)
                    onClose(session)
                }
            }
        }
    }

    /// Only the same user gets in.
    private static func admit(_ fd: Int32, id: Int) -> BridgeSession? {
        var user = uid_t.max, group = gid_t.max
        guard getpeereid(fd, &user, &group) == 0, user == getuid(),
              (try? prepare(fd)) != nil, (try? limit(SO_SNDTIMEO, to: 5, on: fd)) != nil else { return nil }
        var process: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &process, &size) == 0 else { return nil }
        return BridgeSession(id: id, process: process)
    }

    /// Returns once the other side is gone, or sends something that isn't a request.
    private static func serve(
        _ fd: Int32, _ session: BridgeSession, _ handler: @escaping @Sendable (BridgeCall, BridgeSession) async -> BridgeResponse
    ) {
        final class Box: @unchecked Sendable { var response: BridgeResponse? }
        while let data = try? read(fd, limit: maxRequestSize), let call = try? JSONDecoder().decode(BridgeCall.self, from: data) {
            let box = Box(), done = DispatchSemaphore(value: 0)
            Task {
                box.response = await handler(call, session)
                done.signal()
            }
            done.wait()
            do {
                try write(JSONEncoder().encode(box.response), to: fd)
            } catch {
                return NSLog("Bridge reply failed: \(error)")
            }
        }
    }

    // MARK: Plumbing

    private static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure("socket") }
        do { try prepare(fd) } catch { close(fd); throw error }
        return fd
    }

    private static func prepare(_ fd: Int32) throws {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw failure("setsockopt") }
    }

    private static func limit(_ option: Int32, to seconds: Int, on fd: Int32) throws {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, option, &limit, socklen_t(MemoryLayout<timeval>.size)) == 0 else { throw failure("setsockopt") }
    }

    private static func withAddress(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw BridgeError.socket("Socket path is too long: \(path)") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    fileprivate static func write(_ data: Data, to fd: Int32) throws {
        let length = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        try (length + data).withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress! + sent, buffer.count - sent)
                if count < 0 {
                    if errno == EINTR { continue }
                    if errno == EPIPE || errno == ECONNRESET { throw BridgeError.closed }
                    throw failure("write")
                }
                sent += count
            }
        }
    }

    fileprivate static func read(_ fd: Int32, limit: Int = .max) throws -> Data {
        let length = try read(fd, count: 4).reduce(0) { $0 << 8 | Int($1) }
        guard length <= limit else { throw BridgeError.socket("Message too large") }
        return try read(fd, count: length)
    }

    private static func read(_ fd: Int32, count: Int) throws -> Data {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: min(count, 64 * 1024))
        while data.count < count {
            let got = Darwin.read(fd, &chunk, min(chunk.count, count - data.count))
            if got == 0 { throw BridgeError.closed }
            if got < 0 {
                if errno == EINTR { continue }
                if errno == ECONNRESET { throw BridgeError.closed }
                throw failure("read")
            }
            data.append(contentsOf: chunk[..<got])
        }
        return data
    }

    private static func failure(_ call: String) -> BridgeError {
        .socket("\(call): \(String(cString: strerror(errno)))")
    }
}
