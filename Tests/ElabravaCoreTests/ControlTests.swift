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
        #expect(open.call == .open(command: nil, directory: "/tmp", window: false))
        let window = try Control.parse(#"{"id":3,"method":"open","params":{"window":true}}"#).get()
        #expect(window.call == .open(command: nil, directory: nil, window: true))
        let keys = try Control.parse(#"{"id":4,"method":"keys","params":{"tab":1,"keys":["ctrl+c","Up","enter"]}}"#).get()
        #expect(keys.call == .keys(tab: 1, keys: ["ctrl+c", "up", "enter"].compactMap(KeyChord.init(named:))))
        let wait = try Control.parse(#"{"id":5,"method":"wait","params":{"tab":1,"regex":"^\\$ $"}}"#).get()
        #expect(wait.call == .wait(tab: 1, pattern: try .compiled("^\\$ $"), timeoutMilliseconds: Control.defaultWait))
        let reload = try Control.parse(#"{"id":6,"method":"reload"}"#).get()
        #expect(reload.call == .reload)
        #expect(reload.call.tab == nil)
        let zoom = try Control.parse(#"{"id":6,"method":"zoom","params":{"tab":2,"step":"out"}}"#).get()
        #expect(zoom.call == .zoom(tab: 2, step: .smaller))
        #expect(zoom.call.tab == 2)
        let color = try Control.parse(##"{"id":7,"method":"color","params":{"tab":3,"color":"#F80"}}"##).get()
        #expect(color.call == .color(tab: 3, color: .rgb(RGB(hex: "#ff8800")!)))
        #expect(color.call.tab == 3)
        let named = try Control.parse(#"{"id":7,"method":"color","params":{"tab":3,"color":"bright-blue"}}"#).get()
        #expect(named.call == .color(tab: 3, color: .palette(12)))
        // Empty, null or missing gives the tab back to the rules.
        for params in [#"{"tab":3,"color":""}"#, #"{"tab":3,"color":null}"#, #"{"tab":3}"#] {
            let clear = try Control.parse(#"{"id":7,"method":"color","params":\#(params)}"#).get()
            #expect(clear.call == .color(tab: 3, color: nil))
        }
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
        #expect(error(#"{"id":7,"method":"zoom","params":{"tab":1,"step":"up"}}"#) != nil)
        #expect(error(#"{"id":7,"method":"zoom","params":{"tab":1}}"#) != nil)
        #expect(error(#"{"id":7,"method":"open","params":{"window":"yes"}}"#)?.contains("`window` is true or false.") == true)
        #expect(error(#"{"id":7,"method":"color","params":{"tab":1,"color":"orange"}}"#)?.contains("`color` is") == true)
        #expect(error(#"{"id":7,"method":"color","params":{"color":"red"}}"#) != nil)
    }

    @Test func aResponseIsOneLine() {
        #expect(Control.Response(id: 1, result: [:]).line == #"{"id":1,"result":{}}"#)
        let failure = Control.Response(id: 2, error: Control.Failure(.noSuchTab, "There is no tab 9."))
        #expect(failure.line == #"{"error":{"code":"no_such_tab","message":"There is no tab 9."},"id":2}"#)
        let tab = Control.Tab(id: 1, title: "zsh", columns: 80, rows: 24, pid: 42).json
        #expect(
            tab.line
                == #"{"bell":false,"broadcast":false,"color":null,"columns":80,"connection":null,"folder":null,"host":null,"id":1,"pid":42,"#
                + #""progress":null,"rows":24,"#
                + #""secure_input":false,"status":null,"title":"zsh"}"#
        )
        let busy = Control.Tab(
            id: 2, title: "make", columns: 80, rows: 24, pid: nil, progress: ProgressReport(.set, percent: 42), bell: true
        ).json
        #expect(busy["progress"] == ["state": "set", "percent": 42])
        #expect(busy["bell"] == .bool(true))
        let locked = Control.Tab(id: 3, title: "sudo", columns: 80, rows: 24, pid: 7, secureInput: true).json
        #expect(locked["secure_input"] == .bool(true))
        let remote = Control.Tab(id: 4, title: "ssh", columns: 80, rows: 24, pid: 8, folder: "web1:/var/log", host: "web1")
        #expect(remote.json["folder"] == "web1:/var/log")
        #expect(remote.json["host"] == "web1")
        let lost = Control.Tab(id: 5, title: "web1", columns: 80, rows: 24, pid: nil, connection: "lost")
        #expect(lost.json["connection"] == "lost")
        let shared = Control.Tab(id: 6, title: "web2", columns: 80, rows: 24, pid: 9, broadcast: true)
        #expect(shared.json["broadcast"] == .bool(true))
        let colored = Control.Tab(id: 5, title: "prod", columns: 80, rows: 24, pid: 9, color: RGB(hex: "#e5484d"))
        #expect(colored.json["color"] == "#e5484d")
    }

    /// A regex is compiled once, in `parse`; one too long is refused, and
    /// one that backtracks without end gives up within its budget.
    @Test func aRegexIsBounded() throws {
        let long = String(repeating: "a", count: Control.Pattern.longestRegex + 1)
        #expect(throws: Control.Failure.self) { try Control.Pattern.compiled(long) }
        let refused = Control.parse(#"{"id":7,"method":"wait","params":{"tab":1,"regex":"\#(long)"}}"#)
        #expect((try? refused.get()) == nil)
        let pattern = try Control.Pattern.compiled("(a+)+$")
        let start = ProcessInfo.processInfo.systemUptime
        #expect(!pattern.matches([String(repeating: "a", count: 40) + "b"]))
        #expect(ProcessInfo.processInfo.systemUptime - start < 2)
    }

    @Test func aPatternMatchesTheScreen() throws {
        let lines = ["% echo hola", "hola", "% "]
        #expect(Control.Pattern.text("hola").matches(lines))
        #expect(!Control.Pattern.text("adiós").matches(lines))
        #expect(try Control.Pattern.compiled("^hola$").matches(lines))
        #expect(try !Control.Pattern.compiled("^ola").matches(lines))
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
        let terminal = Terminal(columns: 20, rows: 3)
        func bytes(_ name: String) -> String? {
            KeyChord(named: name).map { String(decoding: $0.bytes(in: terminal), as: UTF8.self) }
        }
        #expect(bytes("enter") == "\r")
        #expect(bytes("return") == "\r")
        #expect(bytes("ESC") == "\u{1b}")
        #expect(bytes("backspace") == "\u{7f}")
        #expect(bytes("space") == " ")
        #expect(bytes("pageup") == "\u{1b}[5~")
        #expect(bytes("shift+f5") == "\u{1b}[15;2~")
        #expect(bytes("ctrl+c") == "\u{03}")
        #expect(bytes("ctrl+d") == "\u{04}")
        #expect(bytes("ctrl+z") == "\u{1a}")
        #expect(bytes("ctrl+l") == "\u{0c}")
        #expect(bytes("ctrl+[") == "\u{1b}")
        #expect(bytes("alt+b") == "\u{1b}b")
        #expect(bytes("shift+a") == "A")
        #expect(bytes("up") == "\u{1b}[A")
        // The program's modes count: vim's application cursor keys.
        terminal.write("\u{1b}[?1h")
        #expect(bytes("up") == "\u{1b}OA")
        #expect(KeyChord(named: "ctrl+") == nil)
        #expect(KeyChord(named: "hyper+q") == nil)
        #expect(KeyChord(named: "f13") == nil)
        #expect(KeyChord(named: "ctrl+é") == nil)
    }
}
