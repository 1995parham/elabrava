import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ControlTests {
    @Test func jsonKeepsItsShapeAndSortsKeys() {
        let line = #"{"b":[1,2.5,"x",true,null],"a":{"c":false}}"#
        let value = JSON(line: line)
        #expect(value == ["b": [1, .double(2.5), "x", true, nil], "a": ["c": false]])
        #expect(value?.line == #"{"a":{"c":false},"b":[1,2.5,"x",true,null]}"#)
        #expect(JSON(line: "{not json") == nil)
        #expect(JSON.double(3).int == 3)
        #expect(JSON.double(3.5).int == nil)
    }

    @Test func aRequestIsParsed() throws {
        let send = try Control.parse(#"{"id":1,"method":"send","params":{"tab":2,"text":"echo hola\r"}}"#).get()
        #expect(send == Control.Request(id: 1, call: .send(tab: 2, text: "echo hola\r")))
        let list = try Control.parse(#"{"id":"a","method":"list"}"#).get()
        #expect(list == Control.Request(id: "a", call: .list))
        let open = try Control.parse(#"{"id":3,"method":"open","params":{"directory":"/tmp"}}"#).get()
        #expect(open.call == .open(command: nil, directory: "/tmp"))
        let keys = try Control.parse(#"{"id":4,"method":"keys","params":{"tab":1,"keys":["ctrl+c","Up","enter"]}}"#).get()
        #expect(keys.call == .keys(tab: 1, bytes: "\u{03}\u{1b}[A\r"))
        let wait = try Control.parse(#"{"id":5,"method":"wait","params":{"tab":1,"regex":"^\\$ $"}}"#).get()
        #expect(wait.call == .wait(tab: 1, pattern: .regex("^\\$ $"), timeoutMilliseconds: Control.defaultWait))
    }

    @Test func aBadRequestSaysWhyWithItsId() {
        func error(_ line: String) -> String? {
            guard case .failure(let response) = Control.parse(line) else { return nil }
            return response.line
        }
        #expect(error("hola")?.hasPrefix(#"{"error":{"code":"bad_request""#) == true)
        #expect(error("hola")?.hasSuffix(#""id":null}"#) == true)
        #expect(error(#"{"id":7,"method":"dance"}"#)?.contains(#""id":7"#) == true)
        #expect(error(#"{"id":7,"method":"send","params":{"tab":"one","text":"x"}}"#) != nil)
        #expect(error(#"{"id":7,"method":"keys","params":{"tab":1,"keys":["hyper+q"]}}"#) != nil)
        #expect(error(#"{"id":7,"method":"wait","params":{"tab":1,"regex":"("}}"#) != nil)
        #expect(error(#"{"id":7,"method":"wait","params":{"tab":1,"text":"a","regex":"a"}}"#) != nil)
        #expect(error(#"{"id":7,"method":"wait","params":{"tab":1,"text":"a","timeout_ms":60001}}"#) != nil)
    }

    @Test func aResponseIsOneLine() {
        #expect(Control.Response(id: 1, result: [:]).line == #"{"id":1,"result":{}}"#)
        let failure = Control.Response(id: 2, error: Control.Failure(.noSuchTab, "There is no tab 9."))
        #expect(failure.line == #"{"error":{"code":"no_such_tab","message":"There is no tab 9."},"id":2}"#)
        let tab = Control.Tab(id: 1, title: "zsh", columns: 80, rows: 24, pid: 42).json
        #expect(tab.line == #"{"columns":80,"id":1,"pid":42,"rows":24,"title":"zsh"}"#)
    }

    @Test func aPatternMatchesTheScreen() {
        let lines = ["% echo hola", "hola", "% "]
        #expect(Control.Pattern.text("hola").matches(lines))
        #expect(!Control.Pattern.text("adiós").matches(lines))
        #expect(Control.Pattern.regex("^hola$").matches(lines))
        #expect(!Control.Pattern.regex("^ola").matches(lines))
        // A match may cross a line's end.
        #expect(Control.Pattern.text("hola\n%").matches(lines))
    }

    @Test func theSocketIsUnderXDGStateHome() {
        #expect(Control.socketPath(environment: ["ELABRAVA_SOCKET": "/tmp/s.sock"]) == "/tmp/s.sock")
        #expect(
            Control.socketPath(environment: ["XDG_STATE_HOME": "/tmp/state"], home: "/home/x")
                == "/tmp/state/elabrava/control.sock")
        #expect(Control.socketPath(environment: [:], home: "/home/x") == "/home/x/.local/state/elabrava/control.sock")
    }

    @Test func keyNamesSendWhatTheKeyboardSends() {
        #expect(Key.bytes(named: "enter") == "\r")
        #expect(Key.bytes(named: "return") == "\r")
        #expect(Key.bytes(named: "ESC") == "\u{1b}")
        #expect(Key.bytes(named: "backspace") == "\u{7f}")
        #expect(Key.bytes(named: "pageup") == "\u{1b}[5~")
        #expect(Key.bytes(named: "ctrl+c") == "\u{03}")
        #expect(Key.bytes(named: "ctrl+d") == "\u{04}")
        #expect(Key.bytes(named: "ctrl+z") == "\u{1a}")
        #expect(Key.bytes(named: "ctrl+l") == "\u{0c}")
        #expect(Key.bytes(named: "ctrl+[") == "\u{1b}")
        #expect(Key.bytes(named: "ctrl+1") == nil)
        #expect(Key.bytes(named: "ctrl+") == nil)
        #expect(Key.bytes(named: "f13") == nil)
    }
}
