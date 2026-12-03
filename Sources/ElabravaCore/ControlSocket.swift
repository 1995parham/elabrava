import Foundation

/// The control socket's server: a Unix domain socket, never TCP, that any
/// process of the same user may connect to. The folder it makes is 0700 and
/// the socket 0600. Requests reach `handler` on the main queue, and each one
/// gets its answer through the `reply` it is given, at once or later (a
/// `wait`).
@MainActor
public final class ControlServer {
    public enum Failure: Error, Equatable {
        /// Another live process listens there: it is not taken over.
        case inUse(path: String)
        /// A file that is not a socket is there: it is not removed.
        case notASocket(path: String)
        /// The path is longer than a socket address holds (103 bytes).
        case tooLong(path: String)
        case system(call: String, errno: Int32)
    }

    public typealias Handler = @MainActor (Control.Request, @escaping @MainActor (Control.Response) -> Void) -> Void

    public let path: String
    private let listener: Int32
    private let source: DispatchSourceRead
    private let handler: Handler
    private var clients: [ObjectIdentifier: Connection] = [:]

    /// Listens at `path`, after removing a stale socket that no process
    /// listens on.
    public init(path: String, handler: @escaping Handler) throws(Failure) {
        guard var address = socketAddress(path) else { throw .tooLong(path: path) }
        self.path = path
        self.handler = handler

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
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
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

    private func accept() {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        let connection = Connection(fd: fd)
        connection.onLine = { [weak self, weak connection] line in
            guard let self, let connection else { return }
            switch Control.parse(line) {
            case .failure(let response):
                connection.send(response.line)
            case .success(let request):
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
/// until the socket takes it, so a large screen is never cut.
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
    private let descriptor: Descriptor
    private let reader: DispatchSourceRead
    private var writer: DispatchSourceWrite?
    private var input = Data()
    private var output = Data()
    private var readEnded = false
    private var closed = false

    /// The longest line taken: a request is small.
    private static let longestLine = 1 << 20

    init(fd: Int32) {
        self.fd = fd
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

    func close() {
        guard !closed else { return }
        closed = true
        reader.cancel()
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
