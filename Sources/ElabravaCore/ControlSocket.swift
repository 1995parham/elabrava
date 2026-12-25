import Foundation

/// The control socket's server: a Unix domain socket, never TCP, that only
/// processes of the same user may connect to (`getpeereid`). The folder it
/// makes is 0700, a folder of another user or that others may write to is
/// refused, and the socket is 0600 from its start. Requests reach `handler`
/// on the main queue, and each one gets its answer through the `reply` it
/// is given, at once or later (a `wait`).
@MainActor
public final class ControlServer {
    public enum Failure: Error, Equatable {
        /// Another live process listens there: it is not taken over.
        case inUse(path: String)
        /// A file that is not a socket is there: it is not removed.
        case notASocket(path: String)
        /// The path is longer than a socket address holds (103 bytes).
        case tooLong(path: String)
        /// The folder belongs to another user, or others may write to it,
        /// so another user could put their own socket there.
        case unsafeFolder(path: String)
        case system(call: String, errno: Int32)
    }

    public typealias Handler = @MainActor (Control.Request, @escaping @MainActor (Control.Response) -> Void) -> Void

    /// What one connection may hold, so a client that writes without
    /// reading cannot grow the app without end.
    public struct Limits: Sendable {
        /// The answers not yet written; past it the connection is closed.
        public var output: Int
        /// The requests waiting for an answer (a `wait`); one more gets a
        /// `bad_request`.
        public var pending: Int
        /// Past this much output the connection is not read until the
        /// client takes the answers.
        public var highWater: Int

        public init(output: Int = 64 << 20, pending: Int = 64, highWater: Int = 1 << 20) {
            self.output = output
            self.pending = pending
            self.highWater = highWater
        }
    }

    public let path: String
    private let listener: Int32
    private let source: DispatchSourceRead
    private let handler: Handler
    private let limits: Limits
    private var clients: [ObjectIdentifier: Connection] = [:]

    /// Listens at `path`, after removing a stale socket that no process
    /// listens on.
    public init(path: String, limits: Limits = Limits(), handler: @escaping Handler) throws(Failure) {
        guard var address = socketAddress(path) else { throw .tooLong(path: path) }
        self.path = path
        self.handler = handler
        self.limits = limits

        let folder = (path as NSString).deletingLastPathComponent
        if !folder.isEmpty, !FileManager.default.fileExists(atPath: folder) {
            do {
                try FileManager.default.createDirectory(
                    atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                throw .system(call: "mkdir", errno: Int32((error as NSError).code))
            }
        }
        var status = stat()
        guard stat(folder.isEmpty ? "." : folder, &status) == 0 else { throw .system(call: "stat", errno: errno) }
        guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == getuid(), status.st_mode & 0o022 == 0 else {
            throw .unsafeFolder(path: folder)
        }
        if lstat(path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFSOCK else { throw .notASocket(path: path) }
            if let probe = try? ControlClient.connect(path) {
                close(probe)
                throw .inUse(path: path)
            }
            unlink(path)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system(call: "socket", errno: errno) }
        // bind makes the file with the umask's mode; under 077 it is never
        // open to others, not even until the chmod.
        let mask = umask(0o077)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(mask)
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
            let failure = errno
            close(fd)
            throw .system(call: "bind", errno: failure)
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listener = fd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.accept() } }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    /// Stops listening, removes the socket file, and hangs up on every client.
    public func stop() {
        guard !source.isCancelled else { return }
        source.cancel()
        unlink(path)
        for connection in clients.values { connection.close() }
        clients = [:]
    }

    /// The process at the other end of a client's socket.
    private static func peer(of fd: Int32) -> pid_t? {
        var pid = pid_t()
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return pid
    }

    private func accept() {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        var user = uid_t()
        var group = gid_t()
        guard getpeereid(fd, &user, &group) == 0, user == getuid() else {
            close(fd)
            return
        }
        let connection = Connection(fd: fd, limits: limits)
        connection.onLine = { [weak self, weak connection] line in
            guard let self, let connection else { return }
            switch Control.parse(line) {
            case .failure(let response):
                connection.send(response.line)
            case .success(var request):
                if case .secret(var secret) = request.call {
                    secret.asker = Self.peer(of: fd).flatMap { SecretAsker(peer: $0, claimed: secret.pid.map(pid_t.init)) }
                    request.call = .secret(secret)
                }
                guard connection.pending < limits.pending else {
                    let failure = Control.Failure(
                        .badRequest, "At most \(limits.pending) requests wait for their answers on one connection.")
                    return connection.send(Control.Response(id: request.id, error: failure).line)
                }
                connection.pending += 1
                handler(request) { [weak connection] response in
                    connection?.pending -= 1
                    connection?.send(response.line)
                }
            }
        }
        connection.onClose = { [weak self, weak connection] in
            guard let connection else { return }
            self?.clients[ObjectIdentifier(connection)] = nil
        }
        clients[ObjectIdentifier(connection)] = connection
        connection.start()
    }
}

/// One client of the server: lines in, lines out, with the output kept
/// until the socket takes it, so a large screen is never cut. Past
/// `Limits.highWater` it stops reading, and past `Limits.output` it closes.
@MainActor
private final class Connection {
    var onLine: ((String) -> Void)?
    var onClose: (() -> Void)?
    /// Requests that have no answer yet; the connection stays open for them
    /// after the client stops writing.
    var pending = 0 {
        didSet { closeIfDone() }
    }

    private let fd: Int32
    private let limits: ControlServer.Limits
    private let descriptor: Descriptor
    private let reader: DispatchSourceRead
    private var writer: DispatchSourceWrite?
    private var input = Data()
    private var output = Data()
    private var readEnded = false
    private var readerSuspended = false
    private var closed = false

    /// The longest line taken: a request is small.
    private static let longestLine = 1 << 20

    init(fd: Int32, limits: ControlServer.Limits) {
        self.fd = fd
        self.limits = limits
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        descriptor = Descriptor(fd: fd)
        reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    }

    func start() {
        reader.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read() } }
        watch(reader)
    }

    func send(_ line: String) {
        guard !closed else { return }
        output.append(Data((line + "\n").utf8))
        flush()
    }

    /// Reads only while the output is under the high-water mark.
    private func throttle() {
        guard !closed, !readEnded else { return }
        let full = output.count > limits.highWater
        if full, !readerSuspended {
            reader.suspend()
        } else if !full, readerSuspended {
            reader.resume()
        } else {
            return
        }
        readerSuspended = full
    }

    func close() {
        guard !closed else { return }
        closed = true
        reader.cancel()
        // A suspended source finishes its cancel only once resumed.
        if readerSuspended {
            readerSuspended = false
            reader.resume()
        }
        writer?.cancel()
        descriptor.released = true
        descriptor.end()
        onClose?()
    }

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0 else {
            readEnded = true
            reader.cancel()
            return closeIfDone()
        }
        input.append(contentsOf: buffer[0..<count])
        while let newline = input.firstIndex(of: UInt8(ascii: "\n")) {
            let line = String(decoding: input[input.startIndex..<newline], as: UTF8.self)
            input.removeSubrange(input.startIndex...newline)
            if !line.trimmingCharacters(in: .whitespaces).isEmpty { onLine?(line) }
            if closed { return }
        }
        if input.count > Self.longestLine { close() }
    }

    private func flush() {
        while !output.isEmpty {
            let count = output.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
            if count > 0 {
                output.removeFirst(count)
            } else if errno == EAGAIN || errno == EINTR {
                break
            } else {
                return close()
            }
        }
        if output.count > limits.output { return close() }
        throttle()
        if output.isEmpty {
            writer?.cancel()
            writer = nil
            closeIfDone()
        } else if writer == nil {
            let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.flush() } }
            watch(source)
            writer = source
        }
    }

    private func closeIfDone() {
        if readEnded, pending == 0, output.isEmpty { close() }
    }

    /// Starts a source on the descriptor; the descriptor is closed only
    /// after every source on it has finished cancelling, as Dispatch asks.
    private func watch(_ source: DispatchSourceProtocol) {
        descriptor.sources += 1
        source.setCancelHandler { [descriptor] in
            MainActor.assumeIsolated {
                descriptor.sources -= 1
                descriptor.end()
            }
        }
        source.resume()
    }
}

/// A client's file descriptor and the sources that use it.
@MainActor
private final class Descriptor {
    let fd: Int32
    var sources = 0
    var released = false
    private var closed = false

    init(fd: Int32) { self.fd = fd }

    func end() {
        guard released, sources == 0, !closed else { return }
        closed = true
        Darwin.close(fd)
    }
}

/// The other end: one request line, one response line, blocking. For the
/// `ctl` command and the MCP server, which run off any main loop.
public enum ControlClient {
    public enum Failure: Error, Equatable {
        /// No socket, or no process listens on it.
        case notRunning
        case failed(String)
    }

    /// Sends one request line and gives the response line. `timeout` is how
    /// long to wait for the answer; a `wait` takes up to a minute.
    public static func call(path: String, line: String, timeout: TimeInterval = 75) throws(Failure) -> String {
        let fd = try connect(path)
        defer { close(fd) }
        var limit = timeval(tv_sec: Int(timeout), tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        let request = Data((line + "\n").utf8)
        var offset = 0
        while offset < request.count {
            let count = request.withUnsafeBytes { write(fd, $0.baseAddress! + offset, $0.count - offset) }
            if count > 0 {
                offset += count
            } else if errno != EINTR {
                throw .failed("The request could not be sent: \(String(cString: strerror(errno))).")
            }
        }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                // Only the new bytes can hold the newline: a long answer
                // is not searched again after each read.
                let searched = response.count
                response.append(contentsOf: buffer[0..<count])
                if let newline = response[searched...].firstIndex(of: UInt8(ascii: "\n")) {
                    return String(decoding: response[..<newline], as: UTF8.self)
                }
            } else if count < 0, errno == EINTR {
                continue
            } else if count < 0, errno == EAGAIN {
                throw .failed("Elabrava did not answer in \(Int(timeout)) seconds.")
            } else {
                throw .failed("Elabrava closed the connection without an answer.")
            }
        }
    }

    /// A connected socket, or `notRunning`.
    static func connect(_ path: String) throws(Failure) -> Int32 {
        guard var address = socketAddress(path) else { throw .failed("The socket path is too long: \(path)") }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .failed("No socket: \(String(cString: strerror(errno))).") }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let failure = errno
            close(fd)
            if failure == ENOENT || failure == ECONNREFUSED { throw .notRunning }
            throw .failed("Could not connect to \(path): \(String(cString: strerror(failure))).")
        }
        return fd
    }
}

/// A Unix socket address for `path`; nil when the path does not fit.
private func socketAddress(_ path: String) -> sockaddr_un? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard !bytes.isEmpty, bytes.count < capacity else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: bytes)
    }
    return address
}
