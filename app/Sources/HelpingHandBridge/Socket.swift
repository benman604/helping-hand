import Foundation

public enum BridgeError: Error {
    /// Nothing is listening: the app isn't running.
    case appNotRunning
    case socket(String)
}

/// A Unix socket between the MCP server and the app. Each connection carries
/// one request and one response; each side closes its writing end when done.
public enum BridgeSocket {
    private static let maxRequestSize = 64 * 1024

    /// In a folder only this user can open. Tests override it.
    static var path: String {
        ProcessInfo.processInfo.environment["HELPING_HAND_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Application Support/Helping Hand/app.sock"
    }

    // MARK: MCP server side

    /// Blocks until the app answers.
    public static func send(_ request: BridgeRequest) throws -> BridgeResponse {
        let fd = try makeSocket(timeout: 60) // The first read of a new build is slow.
        defer { close(fd) }
        guard try withAddress({ connect(fd, $0, $1) }) == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED { throw BridgeError.appNotRunning }
            throw failure("connect")
        }
        try write(JSONEncoder().encode(request), to: fd)
        shutdown(fd, SHUT_WR)
        return try JSONDecoder().decode(BridgeResponse.self, from: readAll(fd))
    }

    // MARK: App side

    /// Answers requests until the process exits.
    public static func listen(_ handler: @escaping @Sendable (BridgeRequest) async -> BridgeResponse) throws {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let server = try makeSocket(timeout: nil)
        unlink(path) // Left over from the last run.
        guard try withAddress({ bind(server, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              Darwin.listen(server, 8) == 0 else {
            let error = failure("listen")
            close(server)
            throw error
        }

        Thread.detachNewThread {
            while true {
                let client = accept(server, nil, nil)
                guard client >= 0 else {
                    if errno != EINTR && errno != ECONNABORTED { sleep(1) }
                    continue
                }
                DispatchQueue.global().async { answer(client, handler) }
            }
        }
    }

    private static func answer(_ fd: Int32, _ handler: @escaping @Sendable (BridgeRequest) async -> BridgeResponse) {
        var user = uid_t.max, group = gid_t.max
        guard getpeereid(fd, &user, &group) == 0, user == getuid(),
              (try? configure(fd, timeout: 5)) != nil,
              let data = try? readAll(fd, limit: maxRequestSize),
              let request = try? JSONDecoder().decode(BridgeRequest.self, from: data) else {
            close(fd)
            return
        }
        Task {
            let response = await handler(request)
            DispatchQueue.global().async {
                defer { close(fd) }
                do { try write(JSONEncoder().encode(response), to: fd) } catch { NSLog("Bridge reply failed: \(error)") }
            }
        }
    }

    // MARK: Plumbing

    private static func makeSocket(timeout: Int?) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure("socket") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        do { try configure(fd, timeout: timeout) } catch { close(fd); throw error }
        return fd
    }

    private static func configure(_ fd: Int32, timeout: Int?) throws {
        var on: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw failure("setsockopt") }
        if let timeout {
            var limit = timeval(tv_sec: timeout, tv_usec: 0)
            let size = socklen_t(MemoryLayout<timeval>.size)
            guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, size) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, size) == 0 else { throw failure("setsockopt") }
        }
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

    private static func write(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress! + sent, buffer.count - sent)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw failure("write")
                }
                sent += count
            }
        }
    }

    private static func readAll(_ fd: Int32, limit: Int = .max) throws -> Data {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                throw failure("read")
            }
            data.append(contentsOf: chunk[..<count])
            guard data.count <= limit else { throw BridgeError.socket("Message too large") }
        }
    }

    private static func failure(_ call: String) -> BridgeError {
        .socket("\(call): \(String(cString: strerror(errno)))")
    }
}
