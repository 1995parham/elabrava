import Foundation
import Testing

@testable import ElabravaCore

@Suite struct MCPServerTests {
    /// A server whose socket answers from `answer`, and records requests.
    private final class Fake {
        var running = true
        var launched = 0
        var requests: [JSON] = []
        var answer: (JSON) -> JSON = { _ in [:] }

        func server() -> MCPServer {
            MCPServer(
                version: "9.9.9",
                call: { line throws(ControlClient.Failure) in
                    guard self.running else { throw .notRunning }
                    let request = JSON(line: line)!
                    self.requests.append(request)
                    return JSON.object(["id": request["id"]!, "result": self.answer(request)]).line
                },
                launch: {
                    self.launched += 1
                    self.running = true
                    return nil
                })
        }
    }

    private func one(_ server: inout MCPServer, _ line: String) -> JSON? {
        let answers = server.handle(line)
        #expect(answers.count == 1)
        return answers.first.flatMap(JSON.init(line:))
    }

    @Test func aLegacyClientInitializes() {
        var server = Fake().server()
        let initialize = one(
            &server,
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#
        )
        #expect(initialize?["jsonrpc"] == "2.0")
        #expect(initialize?["id"] == 1)
        #expect(initialize?["result"]?["protocolVersion"] == "2025-06-18")
        #expect(initialize?["result"]?["capabilities"] == ["tools": [:]])
        #expect(initialize?["result"]?["serverInfo"]?["version"] == "9.9.9")
        // An unknown version gets the newest legacy one.
        let other = one(&server, #"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        #expect(other?["result"]?["protocolVersion"] == "2025-11-25")
        #expect(server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).isEmpty)
    }

    @Test func aModernClientDiscovers() {
        var server = Fake().server()
        let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}"#
        let discover = one(&server, #"{"jsonrpc":"2.0","id":"d","method":"server/discover","params":{\#(meta)}}"#)
        #expect(discover?["result"]?["supportedVersions"] == ["2026-07-28"])
        #expect(discover?["result"]?["resultType"] == "complete")
        let old = one(
            &server,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2030-01-01"}}}"#
        )
        #expect(old?["error"]?["code"] == -32022)
        #expect(old?["error"]?["data"]?["requested"] == "2030-01-01")
    }

    @Test func theToolsAreListedWithSchemas() {
        var server = Fake().server()
        let list = one(&server, #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = list?["result"]?["tools"]?.array ?? []
        #expect(
            tools.compactMap { $0["name"]?.string } == [
                "elabrava_open", "elabrava_send", "elabrava_keys", "elabrava_screen", "elabrava_wait", "elabrava_list",
                "elabrava_search", "elabrava_close", "elabrava_links", "elabrava_output", "elabrava_history",
                "elabrava_commands", "elabrava_zoom", "elabrava_reload", "elabrava_quick", "elabrava_session", "elabrava_agents",
                "elabrava_color",
            ])
        // Each tool calls a method of the control socket.
        #expect(Set(MCPServer.tools.map(\.method)).isSubset(of: Control.methods))
        for tool in tools {
            #expect(tool["inputSchema"]?["type"] == "object")
            #expect(tool["description"]?.string?.isEmpty == false)
        }
    }

    @Test func aToolCallForwardsToTheSocket() {
        let fake = Fake()
        fake.answer = { request in
            request["method"] == "screen"
                ? ["lines": ["% echo hola", "hola", "% ", "", ""], "title": "zsh", "cursor": ["column": 2, "row": 2]]
                : [:]
        }
        var server = fake.server()
        let send = one(
            &server,
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_send","arguments":{"tab":1,"text":"echo hola\r"}}}"#
        )
        #expect(fake.requests.last?["method"] == "send")
        #expect(fake.requests.last?["params"] == ["tab": 1, "text": "echo hola\r"])
        #expect(send?["result"]?["isError"] == false)

        let screen = one(
            &server, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"elabrava_screen","arguments":{"tab":1}}}"#)
        let content = screen?["result"]?["content"]?.array ?? []
        #expect(content.first == ["type": "text", "text": "% echo hola\nhola\n% "])
        #expect(content.last?["text"]?.string.flatMap(JSON.init(line:))?["title"] == "zsh")
    }

    @Test func historyGivesTheTextFirstOrThePathOfItsFile() {
        let fake = Fake()
        fake.answer = { request in
            request["params"]?["path"] == nil
                ? ["format": "plain", "bytes": 10, "text": "hola\nسلام\n"]
                : ["format": "html", "bytes": 99, "path": "/x/h.html"]
        }
        var server = fake.server()
        let text = one(
            &server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_history","arguments":{"tab":1}}}"#
        )
        #expect(fake.requests.last?["method"] == "history")
        let content = text?["result"]?["content"]?.array ?? []
        #expect(content.first == ["type": "text", "text": "hola\nسلام\n"])
        #expect(content.last?["text"]?.string.flatMap(JSON.init(line:)) == ["format": "plain", "bytes": 10])
        let file = one(
            &server,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"elabrava_history","arguments":{"tab":1,"format":"html","path":"/x/h.html"}}}"#
        )
        #expect(fake.requests.last?["params"] == ["tab": 1, "format": "html", "path": "/x/h.html"])
        let written = file?["result"]?["content"]?.array?.first?["text"]?.string.flatMap(JSON.init(line:))
        #expect(written?["path"] == "/x/h.html")
    }

    @Test func anErrorIsAToolErrorAndAnUnknownToolIsAProtocolError() {
        let fake = Fake()
        var server = MCPServer(
            version: "1",
            call: { line throws(ControlClient.Failure) in
                let id = JSON(line: line)!["id"]!
                return Control.Response(id: id, error: Control.Failure(.noSuchTab, "There is no tab 9.")).line
            }, launch: { nil })
        let missing = one(
            &server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_screen","arguments":{"tab":9}}}"#)
        #expect(missing?["result"]?["isError"] == true)
        #expect(missing?["result"]?["content"]?.array?.first?["text"] == "no_such_tab: There is no tab 9.")

        var other = fake.server()
        let unknown = one(&other, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"rm_rf"}}"#)
        #expect(unknown?["error"]?["code"] == -32602)
        #expect(one(&other, #"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#)?["error"]?["code"] == -32601)
        #expect(one(&other, "{oops")?["error"]?["code"] == -32700)
    }

    @Test func openStartsTheAppWhenItIsNotRunning() {
        let fake = Fake()
        fake.running = false
        fake.answer = { request in
            request["method"] == "list" ? ["tabs": [["id": 1, "title": ""]]] : ["tab": ["id": 2]]
        }
        var server = fake.server()
        let screen = one(
            &server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_screen","arguments":{"tab":1}}}"#)
        #expect(screen?["result"]?["isError"] == true)
        #expect(fake.launched == 0)

        // A plain open gives the new app's first tab; no second window.
        let open = one(
            &server, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"elabrava_open","arguments":{}}}"#)
        #expect(fake.launched == 1)
        #expect(fake.requests.map { $0["method"] } == ["list"])
        #expect(open?["result"]?["content"]?.array?.first?["text"] == #"{"tab":{"id":1,"title":""}}"#)

        // Once it runs, open opens.
        _ = one(
            &server,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"elabrava_open","arguments":{"directory":"/tmp"}}}"#)
        #expect(fake.launched == 1)
        #expect(fake.requests.last?["method"] == "open")
    }

    /// The new app's first tab is in a window of its own already.
    @Test func openInANewWindowStartsTheAppAndGivesItsFirstTab() {
        let fake = Fake()
        fake.running = false
        fake.answer = { request in
            request["method"] == "list" ? ["tabs": [["id": 1, "title": ""]]] : ["tab": ["id": 2]]
        }
        var server = fake.server()
        let open = one(
            &server,
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_open","arguments":{"window":true}}}"#)
        #expect(fake.launched == 1)
        #expect(fake.requests.map { $0["method"] } == ["list"])
        #expect(open?["result"]?["content"]?.array?.first?["text"] == #"{"tab":{"id":1,"title":""}}"#)
    }
}
