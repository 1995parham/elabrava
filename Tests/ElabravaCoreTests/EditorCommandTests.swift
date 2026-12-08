import Foundation
import Testing

@testable import ElabravaCore

/// `[links] editor`: the words, the placeholders, the refused lines, and
/// the editor's run in a new tab's shell and in a tmux window, with file
/// names that try to add a word or a command.
@Suite struct EditorCommandTests {
    @Test func wordsSplitAsAShellDoesWithNothingExpanded() throws {
        #expect(try EditorCommand.words("nvim +{line} {file}") == ["nvim", "+{line}", "{file}"])
        #expect(
            try EditorCommand.words("  code\t--goto   {file}:{line}:{column} ") == ["code", "--goto", "{file}:{line}:{column}"])
        #expect(try EditorCommand.words("'/Applications/My Editor.app/x' {file}") == ["/Applications/My Editor.app/x", "{file}"])
        #expect(try EditorCommand.words(#"a "b \"c\" \\ \d" e\ f"#) == ["a", #"b "c" \ \d"#, "e f"])
        #expect(try EditorCommand.words("a '' \"\" b") == ["a", "", "", "b"])
        #expect(try EditorCommand.words("a 'it''s' x") == ["a", "its", "x"])
        // Nothing a shell would expand acts: they are plain characters.
        #expect(try EditorCommand.words("e $(x) `y` a;b ~ * $HOME") == ["e", "$(x)", "`y`", "a;b", "~", "*", "$HOME"])
        #expect(throws: EditorCommand.Problem.openQuote) { try EditorCommand.words("e 'open {file}") }
        #expect(throws: EditorCommand.Problem.openQuote) { try EditorCommand.words("e \"open {file}") }
        #expect(throws: EditorCommand.Problem.openQuote) { try EditorCommand.words("e {file} \\") }
    }

    @Test func aLineNeedsAProgramAndAFile() throws {
        #expect(try EditorCommand("") == nil)
        #expect(try EditorCommand("   ") == nil)
        #expect(try EditorCommand("nvim +{line} {file}")?.words == ["nvim", "+{line}", "{file}"])
        #expect(throws: EditorCommand.Problem.placeholderInProgram) { try EditorCommand("{file} x") }
        #expect(throws: EditorCommand.Problem.placeholderInProgram) { try EditorCommand("ed{line} {file}") }
        #expect(throws: EditorCommand.Problem.noFile) { try EditorCommand("nvim +{line}") }
        #expect(throws: EditorCommand.Problem.noFile) { try EditorCommand("nvim") }
    }

    @Test func thePlaceholdersFillEachWordOnce() throws {
        let editor = try #require(try EditorCommand("code --goto {file}:{line}:{column} {other}"))
        #expect(editor.arguments(file: "/tmp/a.rs", line: 12, column: 5) == ["code", "--goto", "/tmp/a.rs:12:5", "{other}"])
        // A file's name with a placeholder, a quote, a space or a command
        // in it stays one word, as it is.
        let nvim = try #require(try EditorCommand("nvim +{line} {file}"))
        #expect(nvim.arguments(file: "/tmp/{line} x", line: 3, column: 1) == ["nvim", "+3", "/tmp/{line} x"])
        #expect(nvim.arguments(file: "/tmp/a;b $(x) 'q\"", line: 1, column: 1) == ["nvim", "+1", "/tmp/a;b $(x) 'q\""])
    }

    @Test func settingsTakeTheEditorOrSayWhy() {
        #expect(Settings.defaults.editor == nil)
        #expect(Settings(config: ConfigFile(text: "[links]\neditor = \"nvim +{line} {file}\"")).editor?.words.count == 3)
        let refused = Settings(config: ConfigFile(text: "[links]\neditor = \"nvim +{line}\""))
        #expect(refused.editor == nil)
        #expect(refused.refused == ["links.editor (no word has {file})"])
        #expect(Settings(config: ConfigFile(text: "[links]\neditor = 3")).refused == ["links.editor"])
    }

    /// The new tab's command, run by each shell as a tab's shell runs it,
    /// with a fake editor that writes each argument on a line.
    @Test(arguments: ["/bin/sh", "/bin/bash", "/bin/zsh"])
    func aNewTabRunsTheWordsAsTheyAre(shell: String) throws {
        let folder = try TmuxPickerTests.Folder()
        try folder.write(
            "editor", "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done\nenv | grep -c '^ELABRAVA_EDIT_' || true\n",
            executable: true)
        let file = "/tmp/a b;$(touch pwned)`touch pwned2`'\"{line}.txt"
        let editor = try #require(try EditorCommand("\(folder.path)/editor +{line} {file}"))
        let launch = EditorCommand.launch(editor.arguments(file: file, line: 7, column: 1), folder: folder.path)
        #expect(launch.directory == folder.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", launch.command]
        process.currentDirectoryURL = URL(fileURLWithPath: folder.path)
        process.environment = ["PATH": "/usr/bin:/bin"].merging(launch.environment) { $1 }
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(String(decoding: data, as: UTF8.self) == "+7\n\(file)\n0\n")
        #expect(!FileManager.default.fileExists(atPath: folder.path + "/pwned"))
        #expect(!FileManager.default.fileExists(atPath: folder.path + "/pwned2"))
    }

    @Test func aTmuxWindowGetsTheWordsAfterDashDash() {
        #expect(
            TmuxEditor.newWindow(session: "$3", folder: "/tmp/a#{b}", arguments: ["nvim", "+3", "/tmp/x;"])
                == ["new-window", "-t", "$3:", "-c", "/tmp/a##{b}", "--", "nvim", "+3", "/tmp/x\\;"])
    }

    /// A fake tmux that answers `display-message` for one client and
    /// writes down each call's arguments.
    @Test func aTmuxTabOpensAWindowOfItsClientsSession() throws {
        let folder = try TmuxPickerTests.Folder()
        let script = """
            #!/bin/sh
            for a in "$@"; do printf '[%s]' "$a"; done >> "\(folder.path)/calls"
            echo >> "\(folder.path)/calls"
            case " $* " in
              *" display-message "*) printf '%s\\t$7\\n' "$TTY_ANSWER" ;;
            esac
            """
        try folder.write("tmux", script, executable: true)
        let client = TmuxClient(pid: 1, executable: folder.path + "/tmux", socket: "/tmp/sock")
        let words = ["nvim", "+12", "/tmp/a;b $(x)"]
        #expect(
            TmuxEditor.open(
                words, folder: "/w#x", client: client, tty: "/dev/ttys009",
                environment: ["TTY_ANSWER": "/dev/ttys009"]))
        let calls = folder.read("calls").split(separator: "\n").map(String.init)
        #expect(
            calls == [
                "[-u][-S][/tmp/sock][display-message][-p][-c][/dev/ttys009][#{client_tty}\t#{session_id}]",
                "[-u][-S][/tmp/sock][new-window][-t][$7:][-c][/w##x][--][nvim][+12][/tmp/a;b $(x)]",
            ])
        // tmux answers for another client: no window.
        try folder.write("calls", "")
        #expect(
            !TmuxEditor.open(
                words, folder: "/w", client: client, tty: "/dev/ttys009", environment: ["TTY_ANSWER": "/dev/ttys001"]))
        #expect(folder.read("calls").split(separator: "\n").count == 1)
    }
}
