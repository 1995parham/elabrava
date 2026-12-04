import Foundation
import Testing

@testable import ElabravaCore

/// `Support/xterm-elabrava.terminfo`, compiled with macOS's tic as `just
/// app` compiles it, into a folder named `terminfo` under `resources`.
enum CompiledTerminfo {
    static let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Support/xterm-elabrava.terminfo")

    static let resources: URL = {
        let resources = FileManager.default.temporaryDirectory.appending(path: "elabrava-terminfo-\(UUID().uuidString)")
        let folder = resources.appending(path: "terminfo")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = run("/usr/bin/tic", ["-x", "-o", folder.path, source.path])
        return resources
    }()

    static var folder: URL? { Terminfo.folder(in: resources) }

    /// What `tool` writes to its standard output, with `TERMINFO` set to
    /// the compiled folder; nil when it fails.
    ///
    /// The output goes to a file, not a pipe: a shell another test starts
    /// on a pty at the same moment could inherit the pipe's write end, and
    /// a read to its end would then wait for that shell.
    @discardableResult
    static func run(_ tool: String, _ arguments: [String], terminfo: URL? = nil) -> String? {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        var environment = ["PATH": "/usr/bin:/bin"]
        if let terminfo { environment["TERMINFO"] = terminfo.path }
        process.environment = environment
        let file = FileManager.default.temporaryDirectory.appending(path: "elabrava-terminfo-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
            let output = try? FileHandle(forWritingTo: file)
        else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let started = (try? process.run()) != nil
        try? output.close()
        guard started else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0, let data = try? Data(contentsOf: file) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The bytes of `capability` with `parameters`, as `tput` gives them.
    static func tput(_ capability: String, _ parameters: String...) throws -> String {
        try #require(run("/usr/bin/tput", ["-T", Terminfo.name, capability] + parameters, terminfo: folder))
    }
}

@Suite struct TerminfoTests {
    @Test func theNameNeedsTheCompiledEntry() throws {
        #expect(Terminfo.folder(in: nil) == nil)
        #expect(Terminfo.folder(in: URL(filePath: "/nowhere")) == nil)
        let folder = try #require(CompiledTerminfo.folder)
        #expect(folder.lastPathComponent == "terminfo")
        #expect(Terminfo.term(folder: folder) == "xterm-elabrava")
        #expect(Terminfo.term(folder: nil) == "xterm-256color")
        // The tests run outside the app, which has no entry.
        #expect(Terminfo.bundled == nil)
        #expect(Terminal.terminfoName == "xterm-256color")
    }

    @Test func theEnvironmentNamesTheEntryAndItsFolder() throws {
        let folder = try #require(CompiledTerminfo.folder)
        let plain = Terminfo.environment(["TERM": "dumb", "HOME": "/h"], folder: folder)
        #expect(plain == ["TERM": "xterm-elabrava", "TERMINFO": folder.path, "HOME": "/h"])
        // A TERMINFO of the person's own is still searched, before the
        // system's folder (the empty item).
        let own = Terminfo.environment(["TERMINFO": "/h/ti"], folder: folder)
        #expect(own["TERMINFO"] == folder.path)
        #expect(own["TERMINFO_DIRS"] == "/h/ti:")
        let both = Terminfo.environment(["TERMINFO": "/h/ti", "TERMINFO_DIRS": "/opt/ti"], folder: folder)
        #expect(both["TERMINFO_DIRS"] == "/h/ti:/opt/ti")
        // Without the entry: xterm-256color, and TERMINFO as it was.
        #expect(Terminfo.environment(["TERMINFO": "/h/ti"], folder: nil) == ["TERM": "xterm-256color", "TERMINFO": "/h/ti"])
    }

    @Test func macOSsNcursesReadsTheEntry() throws {
        let folder = try #require(CompiledTerminfo.folder)
        // ncurses 6.0, which macOS has, reads no entry over 4096 bytes.
        let size = try #require(
            try FileManager.default.attributesOfItem(atPath: folder.appending(path: "78/xterm-elabrava").path)[.size] as? Int)
        #expect(size <= 4096)
        let entry = try #require(CompiledTerminfo.run("/usr/bin/infocmp", ["-x", "xterm-elabrava"], terminfo: folder))
        #expect(entry.contains("xterm-elabrava|elabrava|Elabrava terminal emulator,"))
        #expect(try CompiledTerminfo.tput("colors") == "256\n")
        // Programs still find every other entry.
        #expect(CompiledTerminfo.run("/usr/bin/infocmp", ["xterm-256color"], terminfo: folder) != nil)
    }

    @Test func backspaceIsWhatTheKeySends() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        let backspace = KeyChord(named: "backspace").map { String(decoding: $0.bytes(in: terminal), as: UTF8.self) }
        #expect(try CompiledTerminfo.tput("kbs") == backspace)
    }

    @Test func theUnderlineStylesAndColours() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write(try CompiledTerminfo.tput("Smulx", "3") + "a")
        terminal.write(try CompiledTerminfo.tput("Smulx", "4") + CompiledTerminfo.tput("Setulc", "\(0xFF8000)") + "b")
        terminal.write(try CompiledTerminfo.tput("ol") + "c")
        terminal.write(try CompiledTerminfo.tput("Smulx", "0") + "d")
        let row = terminal.screen().rows[0]
        #expect(row[0].underline == .curly)
        #expect(row[1].underline == .dotted)
        #expect(row[1].underlineColor == RGB(red: 255, green: 128, blue: 0))
        #expect(row[2].underline == .dotted)
        #expect(row[2].underlineColor == nil)
        #expect(row[3].underline == Underline.none)
        terminal.write(try CompiledTerminfo.tput("Smulx", "1") + CompiledTerminfo.tput("Setulc1", "1") + "e")
        #expect(terminal.screen().rows[0][4].underlineColor != nil)
    }

    @Test func overlineAndStrikethrough() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write(try CompiledTerminfo.tput("Smol") + CompiledTerminfo.tput("smxx") + "a")
        terminal.write(try CompiledTerminfo.tput("Rmol") + CompiledTerminfo.tput("rmxx") + "b")
        let row = terminal.screen().rows[0]
        #expect(row[0].overline && row[0].strikethrough)
        #expect(!row[1].overline && !row[1].strikethrough)
    }

    @Test func theCursorsShapeAndColour() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write(try CompiledTerminfo.tput("Ss", "6"))
        #expect(terminal.screen().cursorShape == .bar)
        terminal.write(try CompiledTerminfo.tput("Se"))
        #expect(terminal.screen().cursorShape == .block)
        let before = terminal.screen().cursorColor
        terminal.write("\u{1b}]12;#123456\u{07}")
        #expect(terminal.screen().cursorColor == RGB(red: 0x12, green: 0x34, blue: 0x56))
        terminal.write(try CompiledTerminfo.tput("Cr"))
        #expect(terminal.screen().cursorColor == before)
    }

    @Test func theCapabilitiesWithTextParameters() throws {
        // tput passes no text, so these are read as written: OSC 12 for
        // the cursor's colour, OSC 8 for a link (`aHyperlinkTheWayTmuxWritesIt`),
        // OSC 52 for the clipboard.
        let entry = try #require(
            CompiledTerminfo.run("/usr/bin/infocmp", ["-x", "-1", "xterm-elabrava"], terminfo: CompiledTerminfo.folder))
        #expect(entry.contains("\tCs=\\E]12;%p1%s\\007,"))
        #expect(entry.contains("\tHls=\\E]8;%?%p1%l%tid=%p1%s%;;%p2%s\\E\\\\,"))
        #expect(entry.contains("\tMs=\\E]52;%p1%s;%p2%s\\007,"))
    }

    @Test func synchronizedOutputHoldsTheScreen() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write(try CompiledTerminfo.tput("Sync", "1"))
        #expect(terminal.isHeld)
        terminal.write(try CompiledTerminfo.tput("Sync", "2"))
        #expect(!terminal.isHeld)
    }

    @Test func focusReportsAndExtendedKeys() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        #expect(terminal.focusReport(gained: true) == nil)
        terminal.write(try CompiledTerminfo.tput("fe"))
        #expect(terminal.focusReport(gained: true) == Data("\u{1b}[I".utf8))
        terminal.write(try CompiledTerminfo.tput("fd"))
        #expect(terminal.focusReport(gained: true) == nil)
        // ⌃C in modifyOtherKeys state 2.
        let press = KeyPress(keyCode: 0x08, mods: .control, text: "c", unshifted: "c")
        terminal.write(try CompiledTerminfo.tput("Eneks"))
        #expect(String(decoding: terminal.encode(press, optionAsAlt: .left), as: UTF8.self) == "\u{1b}[27;5;99~")
        terminal.write(try CompiledTerminfo.tput("Dseks"))
        #expect(terminal.encode(press, optionAsAlt: .left) == Data([3]))
    }

    @Test func aHyperlinkTheWayTmuxWritesIt() {
        // Hls with an id and a URI, then with neither, as tmux expands it.
        let terminal = Terminal(columns: 40, rows: 3)
        terminal.write("\u{1b}]8;id=1;https://example.com/a\u{1b}\\here\u{1b}]8;;\u{1b}\\ not")
        let links = terminal.links()
        #expect(links.map(\.url) == ["https://example.com/a"])
        #expect(links.first?.text == "here")
        #expect(links.first?.isHyperlink == true)
    }

    @Test func leftAndRightMargins() throws {
        let terminal = Terminal(columns: 10, rows: 3)
        terminal.write(try CompiledTerminfo.tput("Enmg") + CompiledTerminfo.tput("Cmg", "2", "4"))
        terminal.write(try CompiledTerminfo.tput("cup", "0", "2") + "abcdef")
        // Columns 2 to 4 (from 0) hold the text, which wraps inside them.
        #expect(terminal.screen().lines[0] == "  abc")
        #expect(terminal.screen().lines[1] == "  def")
        terminal.write(try CompiledTerminfo.tput("Clmg") + CompiledTerminfo.tput("Dsmg"))
    }

    @Test func theProgressTheFolderAndTheTitle() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        var reports: [ProgressReport] = []
        var folders: [String?] = []
        var titles: [String] = []
        terminal.onProgress = { reports.append($0) }
        terminal.onFolder = { folders.append($0) }
        terminal.onTitle = { titles.append($0) }
        terminal.write(try CompiledTerminfo.tput("Spb", "1", "40"))
        let end = try CompiledTerminfo.tput("fsl")
        terminal.write(try CompiledTerminfo.tput("Swd") + "file://localhost/tmp" + end)
        terminal.write(try CompiledTerminfo.tput("tsl") + "build" + end)
        #expect(reports == [ProgressReport(.set, percent: 40)])
        #expect(folders == ["/tmp"])
        #expect(titles == ["build"])
    }

    @Test func clearingTheHistory() throws {
        let terminal = Terminal(columns: 10, rows: 2)
        for line in 1...5 { terminal.write("\(line)\r\n") }
        #expect(terminal.historyRows > 0)
        terminal.write(try CompiledTerminfo.tput("E3"))
        #expect(terminal.historyRows == 0)
    }
}
