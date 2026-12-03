import Foundation
import Testing

@testable import ElabravaCore

/// The server answers on the main queue, so the client runs on another
/// thread and the test awaits it. The client waits 20 s: other suites run
/// on the main actor at the same time, and on a slow CI runner they held it
/// for more than 5 s (2026-12-03).
@MainActor
@Suite struct ControlSocketTests {
    /// A short folder: a socket path holds at most 103 bytes.
    private func folder() -> String {
        let path = "/tmp/elabrava-test-\(UUID().uuidString.prefix(8))"
        try? FileManager.default.removeItem(atPath: path)
        return path
    }

    private func call(_ path: String, _ line: String) async throws -> String {
        try await Task.detached { try ControlClient.call(path: path, line: line, timeout: 20) }.value
    }

    /// A server that answers `list` with its own count of requests, and
    /// `screen` with a large result.
    private func server(_ path: String) throws -> ControlServer {
        var count = 0
        return try ControlServer(path: path) { request, reply in
            count += 1
            switch request.call {
            case .screen:
                reply(Control.Response(id: request.id, result: ["lines": .array(Array(repeating: "x", count: 50_000))]))
            default:
                reply(Control.Response(id: request.id, result: ["count": .int(count)]))
            }
        }
    }

    @Test func aRequestGetsItsAnswer() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let path = folder + "/state/control.sock"
        let server = try server(path)
        defer { server.stop() }

        #expect(try await call(path, #"{"id":1,"method":"list"}"#) == #"{"id":1,"result":{"count":1}}"#)
        #expect(try await call(path, "nonsense").contains(#""code":"bad_request""#))
        // A response far larger than the socket's buffer arrives whole.
        let screen = try await call(path, #"{"id":"s","method":"screen","params":{"tab":1}}"#)
        #expect(JSON(line: screen)?["result"]?["lines"]?.array?.count == 50_000)

        var status = stat()
        #expect(stat(path, &status) == 0 && status.st_mode & 0o777 == 0o600)
        #expect(stat(folder + "/state", &status) == 0 && status.st_mode & 0o777 == 0o700)
    }

    @Test func aStaleSocketIsReplacedAndALiveOneIsNot() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let path = folder + "/control.sock"
        let first = try server(path)
        // A second app finds the first one listening and leaves it alone.
        #expect(throws: ControlServer.Failure.inUse(path: path)) { try self.server(path) }
        #expect(try await call(path, #"{"id":1,"method":"list"}"#).contains("result"))

        // The first one is gone without removing its file (a crash).
        first.stop()
        let stale = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(stale, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(stale)
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(throws: ControlClient.Failure.notRunning) { try ControlClient.call(path: path, line: "{}") }

        let second = try server(path)
        defer { second.stop() }
        #expect(try await call(path, #"{"id":2,"method":"list"}"#) == #"{"id":2,"result":{"count":1}}"#)
    }

    @Test func aFileThatIsNotASocketIsKept() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = folder + "/control.sock"
        FileManager.default.createFile(atPath: path, contents: Data("mine".utf8))
        #expect(throws: ControlServer.Failure.notASocket(path: path)) { try self.server(path) }
        #expect(FileManager.default.contents(atPath: path) == Data("mine".utf8))
    }

    @Test func noServerIsNotRunning() {
        #expect(throws: ControlClient.Failure.notRunning) {
            try ControlClient.call(path: "/tmp/elabrava-test-none/control.sock", line: "{}")
        }
    }
}
