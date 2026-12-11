import Foundation

/// The person's own keys (`[keybindings]`, `docs/specs/keybindings.md`):
/// each line binds one chord to one action, such as `"cmd+d" =
/// "tmux:split-window -h"`. A chord is a key by its place on the keyboard,
/// so a binding acts with a Persian input source too. The view asks
/// `action(keyCode:mods:)` before the menus and the program get the key.
public struct KeyBindings: Sendable, Equatable {
    /// A key and its modifiers: only Control, Option, Shift and Command
    /// count, not the side of the key or Caps Lock.
    public struct Chord: Sendable, Hashable, CustomStringConvertible {
        public var keyCode: UInt16
        public var mods: KeyMods

        public init(keyCode: UInt16, mods: KeyMods) {
            self.keyCode = keyCode
            self.mods = mods.intersection(Self.counted)
        }

        /// The chord as the config writes it; any key may stand alone.
        public init(_ text: String) throws(Hotkey.Problem) {
            let hotkey = try Hotkey(text, anyKey: true)
            self.init(keyCode: hotkey.keyCode, mods: hotkey.mods)
            name = hotkey.description
            key = hotkey.key
        }

        /// The modifiers a binding names.
        static let counted: KeyMods = [.control, .option, .shift, .command]

        private var name = ""
        /// The key's name as the config wrote it (`d`, `left`, `f5`);
        /// empty for a chord made from a key code.
        public private(set) var key = ""

        public var description: String { name }

        public static func == (left: Chord, right: Chord) -> Bool {
            left.keyCode == right.keyCode && left.mods == right.mods
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(keyCode)
            hasher.combine(mods)
        }
    }

    /// A menu item: by its path of titles (`Window › Move Tab to New
    /// Window`) or by its action's selector (`selectNextTab:`).
    public enum MenuItem: Sendable, Equatable {
        case path([String])
        case selector(String)
    }

    /// What a chord does.
    public enum Action: Sendable, Equatable {
        /// Types the text, as a paste of it would without the brackets.
        case text(String)
        /// Presses each key through the tab's key encoder, so the
        /// program's modes apply (`KeyChord`).
        case keys([KeyChord])
        /// Runs a menu item through the responder chain from the terminal.
        case menu(MenuItem)
        /// Runs a tmux command in the tab's tmux client (`tmuxArguments`).
        case tmux(String)
        /// Takes the chord from the menus: the program gets the key.
        case unbound

        /// Whether holding the key does it again: typing does, a menu item
        /// or a tmux command once per press.
        public var repeats: Bool {
            switch self {
            case .text, .keys, .unbound: true
            case .menu, .tmux: false
            }
        }
    }

    /// Why a binding is refused: its chord and what is wrong.
    public struct Problem: Error, Sendable, Equatable {
        public var message: String

        public init(_ message: String) { self.message = message }
    }

    public private(set) var actions: [Chord: Action] = [:]
    /// The bindings in the file's order, each action as the file writes
    /// it, for Help › Keyboard Shortcuts.
    public private(set) var lines: [Line] = []

    /// One binding as the config writes it.
    public struct Line: Sendable, Equatable {
        public var chord: Chord
        public var action: String
    }

    public init() {}

    /// The bindings of `entries` (the chord's text and the action's, in the
    /// file's order), and a problem for each entry that is refused. A
    /// refused entry binds nothing; the others still bind.
    public static func read(_ entries: [(chord: String, action: String)]) -> (KeyBindings, [Problem]) {
        var bindings = KeyBindings()
        var problems: [Problem] = []
        for (text, action) in entries {
            let chord: Chord
            do { chord = try Chord(text) } catch {
                problems.append(Problem("\"\(text)\": \(error.description)"))
                continue
            }
            guard bindings.actions[chord] == nil else {
                problems.append(Problem("\"\(text)\": the same keys as an earlier binding"))
                continue
            }
            do {
                bindings.actions[chord] = try Self.action(action)
                bindings.lines.append(Line(chord: chord, action: action.trimmingCharacters(in: .whitespaces)))
            } catch {
                problems.append(Problem("\"\(text)\": \(error.message)"))
            }
        }
        return (bindings, problems)
    }

    /// What `keyCode` with `mods` is bound to; nil when it is not.
    public func action(keyCode: UInt16, mods: KeyMods) -> Action? {
        actions[Chord(keyCode: keyCode, mods: mods)]
    }

    public var isEmpty: Bool { actions.isEmpty }

    /// An action as the config writes it: `text:…`, `keys:…`, `menu:…`,
    /// `tmux:…` or `none`.
    public static func action(_ text: String) throws(Problem) -> Action {
        if text.trimmingCharacters(in: .whitespaces).lowercased() == "none" { return .unbound }
        guard let colon = text.firstIndex(of: ":") else {
            throw Problem("an action is text:, keys:, menu:, tmux: or none")
        }
        let kind = text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let rest = String(text[text.index(after: colon)...])
        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        switch kind {
        case "text":
            guard !rest.isEmpty else { throw Problem("text: has no text") }
            return .text(rest)
        case "keys":
            let names = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            guard !names.isEmpty else { throw Problem("keys: names no key") }
            var chords: [KeyChord] = []
            for name in names {
                guard let chord = KeyChord(named: name) else { throw Problem("keys: \"\(name)\" is not a key") }
                chords.append(chord)
            }
            return .keys(chords)
        case "menu":
            return .menu(try menuItem(trimmed))
        case "tmux":
            guard !trimmed.isEmpty else { throw Problem("tmux: has no command") }
            guard !trimmed.contains(where: \.isNewline) else { throw Problem("tmux: is one line") }
            return .tmux(trimmed)
        default:
            throw Problem("\"\(kind)\" is not an action: text:, keys:, menu:, tmux: or none")
        }
    }

    /// `Menu › Item` (or `>`; a submenu adds a step), or a selector: one
    /// word that ends in `:`, such as `selectNextTab:`.
    static func menuItem(_ text: String) throws(Problem) -> MenuItem {
        let problem = Problem("menu: is \"Menu > Item\" or a selector such as selectNextTab:")
        let steps = text.split(whereSeparator: { $0 == "›" || $0 == ">" }).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        if steps.count >= 2 {
            guard steps.allSatisfy({ !$0.isEmpty }) else { throw problem }
            return .path(steps)
        }
        guard text.count > 1, text.hasSuffix(":"), !text.contains(where: \.isWhitespace),
            text.unicodeScalars.allSatisfy({
                $0.isASCII && ($0 == ":" || $0 == "_" || $0.properties.isAlphabetic || ("0"..."9").contains($0))
            })
        else { throw problem }
        return .selector(text)
    }

    /// Whether a menu's or an item's title is a step of a path: case and
    /// a closing `…` or `...` are ignored.
    public static func title(_ title: String, matches step: String) -> Bool {
        func plain(_ text: String) -> String {
            var text = text.trimmingCharacters(in: .whitespaces)
            for end in ["…", "..."] where text.hasSuffix(end) { text = String(text.dropLast(end.count)) }
            return text.trimmingCharacters(in: .whitespaces).lowercased()
        }
        return plain(title) == plain(step)
    }

    // MARK: tmux

    /// Where a `tmux:` action runs: the active pane of a client of tmux
    /// here, by the client's pid (the tab's program), or the current pane
    /// of a session on an ssh host, over the host's shared connection
    /// (`RemoteTmux`).
    public enum TmuxPlace: Sendable, Equatable {
        case client(pid: Int32)
        case host(String, session: String, controlPath: String)
    }

    /// How a `tmux:` action ended.
    public enum TmuxOutcome: Sendable, Equatable {
        case ran
        /// The tab's program is not a client of tmux's default server.
        case noClient
        /// tmux refused the command or did not answer: its error.
        case failed(String)
    }

    /// tmux's arguments that run the commands read from standard input at
    /// `target`, a pane: tmux's own parser reads them, so quotes, `\;`
    /// and `{ }` act as in a config file, and the commands find their
    /// pane, window, session and client from the target.
    public static func tmuxArguments(target: String) -> [String] {
        ["source-file", "-t", target, "-"]
    }

    /// Runs `command` at `place` and says how it went. It waits for tmux
    /// (at most `timeout` for each step), so call it off the main thread.
    public static func runTmux(
        _ command: String, at place: TmuxPlace, tmux: String, ssh: String = "/usr/bin/ssh",
        environment: [String: String], server: String? = nil, timeout: TimeInterval = 2
    ) -> TmuxOutcome {
        switch place {
        case .client(let pid):
            guard
                let lines = TmuxTabs.lines(
                    tmux: tmux, ["list-clients", "-F", "#{client_pid} #{pane_id}"], environment: environment,
                    server: server, timeout: timeout)
            else { return .failed("tmux did not answer") }
            guard let pane = pane(ofClient: pid, in: lines) else { return .noClient }
            let arguments = ["-u"] + (server.map { ["-L", $0] } ?? []) + tmuxArguments(target: pane)
            return run(tmux, arguments, input: command, environment: environment, timeout: timeout)
        case .host(let host, let session, let controlPath):
            let arguments = RemoteTmux.arguments(
                host: host, controlPath: controlPath, tmux: tmuxArguments(target: "=\(session):"))
            return run(ssh, arguments, input: command, environment: environment, timeout: timeout * 2.5)
        }
    }

    /// The active pane of the client with `pid`, from the lines of
    /// `list-clients -F '#{client_pid} #{pane_id}'`.
    static func pane(ofClient pid: Int32, in lines: [String]) -> String? {
        for line in lines {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            if parts.count == 2, Int32(parts[0]) == pid, parts[1].hasPrefix("%") { return parts[1] }
        }
        return nil
    }

    /// Runs `program` with `input` on its standard input.
    private static func run(
        _ program: String, _ arguments: [String], input: String, environment: [String: String], timeout: TimeInterval
    ) -> TmuxOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.environment = TmuxTabs.outside(environment)
        let stdin = Pipe()
        let errors = Pipe()
        process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        do { try process.run() } catch { return .failed("cannot run \(program)") }
        let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        // A program that exits before it reads must not end the app with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? stdin.fileHandleForWriting.write(contentsOf: Data((input + "\n").utf8))
        try? stdin.fileHandleForWriting.close()
        let error = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit else { return .failed("tmux did not answer") }
        guard process.terminationStatus == 0 else {
            let text = String(decoding: error, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(text.isEmpty ? "tmux exited with \(process.terminationStatus)" : text)
        }
        return .ran
    }
}
