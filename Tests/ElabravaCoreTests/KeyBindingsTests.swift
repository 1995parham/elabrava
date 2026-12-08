import Foundation
import Testing

@testable import ElabravaCore

/// `[keybindings]` (`docs/specs/keybindings.md`): the reader's quoted keys
/// and escapes, the chords, the actions, every refusal, the match by key
/// code, and `tmux:` against a fake tmux and a fake ssh in `/bin/sh`.
@Suite struct KeyBindingsTests {
    private func settings(_ lines: String) -> Settings {
        Settings(config: ConfigFile(text: "[keybindings]\n" + lines + "\n"))
    }

    // MARK: The reader

    @Test func aQuotedKeyMayHoldWhatABareKeyCannot() {
        let file = ConfigFile(text: "[keybindings]\n\"cmd+=\" = \"text:a\"\n\"cmd+#\"=\"none\" # a comment\ncmd+d = \"none\"\n")
        #expect(file.keys == ["keybindings.cmd+=", "keybindings.cmd+#", "keybindings.cmd+d"])
        #expect(file.string("keybindings.cmd+=") == "text:a")
        #expect(file.string("keybindings.cmd+#") == "none")
        #expect(file.unreadable.isEmpty)
        // A quoted key needs a closing quote and then `=`.
        #expect(ConfigFile(text: "\"cmd+a = \"x\"\n").unreadable.count == 1)
        #expect(ConfigFile(text: "\"cmd+a\" \"x\"\n").unreadable.count == 1)
        #expect(ConfigFile(text: "\"\" = \"x\"\n").unreadable.count == 1)
    }

    @Test func stringsTakeTheEscapes() {
        let file = ConfigFile(
            text: #"""
                a = "\e[A\n\r\t\b\f\"\\"
                b = "\x1bé\U0001F600\u{1b}\u{6F3}"
                c = "\q"
                """#)
        #expect(file.string("a") == "\u{1B}[A\n\r\t\u{08}\u{0C}\"\\")
        #expect(file.string("b") == "\u{1B}é😀\u{1B}۳")
        // Another character after a backslash stays, as before.
        #expect(file.string("c") == "q")
        for bad in [#"\x1"#, #"\xzz"#, #"\u12"#, #"\u{}"#, #"\u{1234567}"#, #"\u{110000}"#, #"\uD800"#, #"\u{1b"#] {
            let broken = ConfigFile(text: "a = \"\(bad)\"\n")
            #expect(broken["a"] == nil, "\(bad)")
            #expect(broken.unreadable.count == 1, "\(bad)")
        }
    }

    // MARK: Chords

    @Test func aChordIsAKeyByItsPlace() throws {
        let chord = try KeyBindings.Chord("Cmd+Shift+]")
        #expect(chord.keyCode == 0x1E)
        #expect(chord.mods == [.command, .shift])
        #expect(chord.description == "shift+cmd+]")
        #expect(try KeyBindings.Chord("shift+cmd+]") == chord)
        // Any key may stand alone in a terminal's binding.
        #expect(try KeyBindings.Chord("f5").mods == [])
        #expect(try KeyBindings.Chord("enter").keyCode == 0x24)
        #expect(try KeyBindings.Chord("a").keyCode == 0x00)
        // The side of a modifier and Caps Lock do not count.
        #expect(
            KeyBindings.Chord(keyCode: 2, mods: [.command, .rightCommand, .capsLock])
                == KeyBindings.Chord(keyCode: 2, mods: .command))
    }

    @Test func aBindingIsFoundByKeyCodeWhateverTheLayoutTypes() {
        let bindings = settings("\"cmd+d\" = \"tmux:split-window -h\"\n\"ctrl+alt+k\" = \"none\"").keyBindings
        // The key of D types "ی" with a Persian input source: its code is the same.
        #expect(bindings.action(keyCode: 0x02, mods: .command) == .tmux("split-window -h"))
        #expect(bindings.action(keyCode: 0x02, mods: [.command, .rightCommand, .capsLock]) == .tmux("split-window -h"))
        #expect(bindings.action(keyCode: 0x02, mods: [.command, .shift]) == nil)
        #expect(bindings.action(keyCode: 0x02, mods: []) == nil)
        #expect(bindings.action(keyCode: 0x28, mods: [.control, .option, .rightOption]) == .unbound)
    }

    // MARK: Actions

    @Test func everyActionIsRead() throws {
        #expect(try KeyBindings.action("text:echo hi\n") == .text("echo hi\n"))
        #expect(try KeyBindings.action("text: a ") == .text(" a "))
        #expect(try KeyBindings.action("keys:ctrl+a c") == .keys([KeyChord(named: "ctrl+a")!, KeyChord(named: "c")!]))
        #expect(
            try KeyBindings.action("menu:Window > Move Tab to New Window") == .menu(.path(["Window", "Move Tab to New Window"])))
        #expect(try KeyBindings.action("menu: Edit › Find › Find… ") == .menu(.path(["Edit", "Find", "Find…"])))
        #expect(try KeyBindings.action("menu:selectNextTab:") == .menu(.selector("selectNextTab:")))
        #expect(try KeyBindings.action("TMUX: display-popup -E 'htop' ") == .tmux("display-popup -E 'htop'"))
        #expect(try KeyBindings.action(" None ") == .unbound)
        // The text comes from the file with its escapes.
        #expect(
            settings(#""cmd+e" = "text:\e[A\u{6F1}""#).keyBindings.action(keyCode: 0x0E, mods: .command) == .text("\u{1B}[A۱"))
    }

    @Test func aBrokenBindingSaysWhyAndTheOthersStillBind() {
        let read = settings(
            """
            "cmd+d" = "tmux:split-window -h"
            "hyper+a" = "none"
            "cmd+nope" = "none"
            "cmd+" = "none"
            "cmd+cmd+a" = "none"
            "shift+cmd+d" = "none"
            "cmd+shift+d" = "none"
            "cmd+1" = "open:file"
            "cmd+2" = "text:"
            "cmd+3" = "keys:ctrl+a hyper+b"
            "cmd+4" = "keys:"
            "cmd+5" = "menu:Window"
            "cmd+6" = "menu:Window > "
            "cmd+7" = "menu:select next:"
            "cmd+8" = "tmux:  "
            "cmd+9" = "nothing"
            "cmd+0" = 3
            """)
        #expect(read.keyBindings.action(keyCode: 0x02, mods: .command) == .tmux("split-window -h"))
        #expect(read.keyBindings.action(keyCode: 0x02, mods: [.command, .shift]) == .unbound)
        #expect(read.keyBindings.actions.count == 2)
        #expect(
            read.refused == [
                #"keybindings "cmd+0": the action is a quoted string"#,
                #"keybindings "hyper+a": "hyper" is not a modifier: ctrl, alt, option, shift, cmd."#,
                #"keybindings "cmd+nope": "nope" is not a key name or a character of a US layout."#,
                #"keybindings "cmd+": The hotkey has no key after its modifiers."#,
                #"keybindings "cmd+cmd+a": "cmd" is given twice."#,
                #"keybindings "cmd+shift+d": the same keys as an earlier binding"#,
                #"keybindings "cmd+1": "open" is not an action: text:, keys:, menu:, tmux: or none"#,
                #"keybindings "cmd+2": text: has no text"#,
                #"keybindings "cmd+3": keys: "hyper+b" is not a key"#,
                #"keybindings "cmd+4": keys: names no key"#,
                #"keybindings "cmd+5": menu: is "Menu > Item" or a selector such as selectNextTab:"#,
                #"keybindings "cmd+6": menu: is "Menu > Item" or a selector such as selectNextTab:"#,
                #"keybindings "cmd+7": menu: is "Menu > Item" or a selector such as selectNextTab:"#,
                #"keybindings "cmd+8": tmux: has no command"#,
                #"keybindings "cmd+9": an action is text:, keys:, menu:, tmux: or none"#,
            ])
    }

    @Test func noSectionBindsNothing() {
        #expect(Settings.standard.keyBindings.isEmpty)
        #expect(Settings.standard.refused.isEmpty)
        // A key set twice reads as missing, and the reader names the line.
        let twice = ConfigFile(text: "[keybindings]\n\"cmd+d\" = \"none\"\n\"cmd+d\" = \"text:x\"\n")
        #expect(Settings(config: twice).keyBindings.isEmpty)
        #expect(twice.unreadable.count == 1)
    }

    @Test func aMenuTitleMatchesWithoutCaseOrEllipsis() {
        #expect(KeyBindings.title("Agents…", matches: "agents"))
        #expect(KeyBindings.title("Find...", matches: "Find…"))
        #expect(KeyBindings.title(" Move Tab to New Window ", matches: "move tab to new window"))
        #expect(!KeyBindings.title("Find Next", matches: "Find"))
    }

    // MARK: tmux

    /// A folder with a fake tmux and a fake ssh, which write their
    /// arguments and their input to files; the tmux answers `list-clients`
    /// with `clients`.
    private func fakes(clients: String, fails: Bool = false) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-keys-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tmux = """
            #!/bin/sh
            case "$*" in
            *list-clients*) printf '%s\\n' '\(clients)' ;;
            *source-file*)
                printf '%s\\n' "$@" > '\(folder.path)/arguments'
                cat > '\(folder.path)/input'
                \(fails ? "echo '-:1: unknown command: bogus' >&2; exit 1" : "")
                ;;
            esac
            """
        let ssh = """
            #!/bin/sh
            printf '%s\\n' "$@" > '\(folder.path)/arguments'
            cat > '\(folder.path)/input'
            """
        for (name, text) in [("tmux", tmux), ("ssh", ssh)] {
            let file = folder.appending(path: name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return folder
    }

    private func written(_ folder: URL, _ name: String) -> String {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? ""
    }

    @Test func tmuxRunsAtTheActivePaneOfTheTabsClient() throws {
        let folder = try fakes(clients: "41 %3\n42 %7")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = KeyBindings.runTmux(
            "split-window -h -c '#{pane_current_path}'", at: .client(pid: 42), tmux: folder.appending(path: "tmux").path,
            environment: ["PATH": "/usr/bin:/bin", "TMUX": "/tmp/other,1,0", "TMUX_PANE": "%1"], server: "private")
        #expect(outcome == .ran)
        #expect(written(folder, "arguments") == "-u\n-L\nprivate\nsource-file\n-t\n%7\n-\n")
        #expect(written(folder, "input") == "split-window -h -c '#{pane_current_path}'\n")
    }

    @Test func aTabThatIsNoClientRunsNothing() throws {
        let folder = try fakes(clients: "41 %3")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = KeyBindings.runTmux(
            "kill-server", at: .client(pid: 99), tmux: folder.appending(path: "tmux").path, environment: ["PATH": "/usr/bin:/bin"]
        )
        #expect(outcome == .noClient)
        #expect(written(folder, "arguments").isEmpty)
    }

    @Test func tmuxsErrorIsKept() throws {
        let folder = try fakes(clients: "42 %7", fails: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = KeyBindings.runTmux(
            "bogus", at: .client(pid: 42), tmux: folder.appending(path: "tmux").path, environment: ["PATH": "/usr/bin:/bin"])
        #expect(outcome == .failed("-:1: unknown command: bogus"))
    }

    @Test func aHostsTabRunsTmuxOverItsSharedConnection() throws {
        let folder = try fakes(clients: "")
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = KeyBindings.runTmux(
            "new-window", at: .host("build", session: "Main", controlPath: "/state/ssh/%C"),
            tmux: folder.appending(path: "tmux").path, ssh: folder.appending(path: "ssh").path,
            environment: ["PATH": "/usr/bin:/bin"])
        #expect(outcome == .ran)
        let arguments = written(folder, "arguments").split(separator: "\n").map(String.init)
        #expect(
            arguments
                == RemoteTmux.arguments(host: "build", controlPath: "/state/ssh/%C", tmux: ["source-file", "-t", "=Main:", "-"]))
        #expect(written(folder, "input") == "new-window\n")
    }

    @Test func theActivePaneOfAClient() {
        #expect(KeyBindings.pane(ofClient: 7, in: ["7 %2", "8 %3"]) == "%2")
        #expect(KeyBindings.pane(ofClient: 8, in: ["7 %2", "8 %3"]) == "%3")
        #expect(KeyBindings.pane(ofClient: 9, in: ["7 %2"]) == nil)
        #expect(KeyBindings.pane(ofClient: 7, in: ["7 ", "x %1"]) == nil)
    }
}
