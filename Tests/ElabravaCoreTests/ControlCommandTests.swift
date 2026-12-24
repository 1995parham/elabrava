import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ControlCommandTests {
    private func request(_ arguments: [String], _ environment: [String: String] = [:]) -> JSON? {
        guard case .success(let line) = ControlCommand.request(arguments, environment: environment) else { return nil }
        return JSON(line: line)
    }

    @Test func argumentsBecomeARequest() {
        #expect(request(["list"]) == ["id": 1, "method": "list", "params": [:]])
        #expect(
            request(["send", "tab=2", #"text="echo hola\r""#])
                == ["id": 1, "method": "send", "params": ["tab": 2, "text": "echo hola\r"]])
        #expect(request(["open", "directory=/tmp"])?["params"] == ["directory": "/tmp"])
        #expect(request(["keys", "tab=1", "keys=ctrl+c,enter"])?["params"] == ["tab": 1, "keys": ["ctrl+c", "enter"]])
        #expect(request(["keys", "tab=1", #"keys=["up"]"#])?["params"] == ["tab": 1, "keys": ["up"]])
        #expect(request(["screen", #"{"tab":3}"#])?["params"] == ["tab": 3])
        #expect(request(["wait", "tab=1", "text=42"])?["params"] == ["tab": 1, "text": "42"])
        #expect(request(["zoom", "step=in"], ["ELABRAVA_TAB": "2"])?["params"] == ["tab": 2, "step": "in"])
    }

    @Test func theTabComesFromTheShellWhenItIsNotGiven() {
        #expect(request(["screen"], ["ELABRAVA_TAB": "4"])?["params"] == ["tab": 4])
        #expect(request(["screen", "tab=5"], ["ELABRAVA_TAB": "4"])?["params"] == ["tab": 5])
        #expect(request(["list"], ["ELABRAVA_TAB": "4"])?["params"] == [:])
        #expect(request(["reload"], ["ELABRAVA_TAB": "4"])?["params"] == [:])
    }

    @Test func misuseIsAMessage() {
        #expect(request([]) == nil)
        #expect(request(["dance"]) == nil)
        #expect(request(["send", "tab"]) == nil)
        #expect(request(["send", "{broken"]) == nil)
    }

    @Test func anErrorResponseExitsWithOne() {
        #expect(ControlCommand.exitCode(response: #"{"id":1,"result":{}}"#) == 0)
        #expect(ControlCommand.exitCode(response: #"{"error":{"code":"timeout","message":"x"},"id":1}"#) == 1)
    }

    @Test func regexIsAFlagOfSearchAndATextOfWait() throws {
        let search = try ControlCommand.request(["search", "tab=1", "text=error", "regex=true"]).get()
        #expect(JSON(line: search)?["params"]?["regex"] == .bool(true))
        _ = try Control.parse(search).get()
        let wait = try ControlCommand.request(["wait", "tab=1", "regex=42"]).get()
        #expect(JSON(line: wait)?["params"]?["regex"] == .string("42"))
        _ = try Control.parse(wait).get()
    }

    @Test func aSessionsNameMayBeANumber() throws {
        for key in ["name", "layout", "host"] {
            _ = try Control.parse(try ControlCommand.request(["session", "\(key)=0"]).get()).get()
        }
    }
}
