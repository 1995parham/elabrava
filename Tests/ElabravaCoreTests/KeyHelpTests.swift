import Foundation
import Testing

@testable import ElabravaCore

@Suite struct KeyHelpTests {
    @Test func eachBindingIsALineInTheFilesOrder() {
        let (bindings, _) = KeyBindings.read([
            ("cmd+d", " tmux:split-window -h "), ("ctrl+alt+shift+cmd+pageup", "menu:Window > Agents"),
            ("f5", "none"), ("alt+return", "keys:escape enter"),
        ])
        let items = KeyHelp.items(bindings)
        #expect(
            items.map(\.title) == [
                "tmux:split-window -h", "menu:Window > Agents", "Give the Key to the Program", "keys:escape enter",
            ])
        #expect(items.map(\.shortcut) == ["⌘D", "⌃⌥⇧⌘⇞", "F5", "⌥↩"])
        #expect(items.map(\.detail) == Array(repeating: "Your Keys", count: 4))
        #expect(items.map(\.id).compactMap(KeyHelp.chord) == ["cmd+d", "ctrl+alt+shift+cmd+pageup", "f5", "alt+return"])
        #expect(KeyHelp.chord("menu:View/Bigger") == nil)
    }

    @Test func aRefusedBindingHasNoLine() {
        let (bindings, problems) = KeyBindings.read([("cmd+d", "split"), ("cmd+d", "text:a"), ("cmd+d", "text:b")])
        #expect(problems.count == 2)
        #expect(bindings.lines.map(\.action) == ["text:a"])
    }

    @Test func onlyLinesWithAKeyStayAndABindingHidesTheItemOfItsKey() {
        let bindings = [PaletteItem(id: "binding:cmd+d", title: "tmux:split-window -h", shortcut: "⌘D")]
        let others = [
            PaletteItem(id: "menu:Shell/Duplicate", title: "Duplicate", shortcut: "⌘D"),
            PaletteItem(id: "menu:Edit/Copy", title: "Copy", shortcut: "⌘C"),
            PaletteItem(id: "tab:1", title: "Go to Tab: zsh"),
            PaletteItem(id: "tmux-key:c", title: "New window", shortcut: "⌃Space c"),
        ]
        #expect(KeyHelp.lines(bindings: bindings, others: others).map(\.id) == ["binding:cmd+d", "menu:Edit/Copy", "tmux-key:c"])
    }

    @Test func theControlSocketOpensItByTabOrByTmuxClient() throws {
        #expect(try Control.parse(#"{"id":1,"method":"help","params":{"tab":2}}"#).get().call == .help(.tab(2)))
        let client = try Control.parse(#"{"id":2,"method":"help","params":{"client":4242}}"#).get()
        #expect(client.call == .help(.client(4242)))
        #expect(client.call.tab == nil)
        for params in [#"{"client":"x"}"#, #"{"client":0}"#, #"{}"#] {
            guard case .failure = Control.parse(#"{"id":3,"method":"help","params":\#(params)}"#) else {
                Issue.record("\(params) is refused")
                continue
            }
        }
        let tab = try ControlCommand.request(["help"], environment: ["ELABRAVA_TAB": "3"]).get()
        #expect(JSON(line: tab)?["params"] == ["tab": 3])
        let pid = try ControlCommand.request(["help", "client=4242"], environment: ["ELABRAVA_TAB": "3"]).get()
        #expect(JSON(line: pid)?["params"] == ["client": 4242])
    }
}
