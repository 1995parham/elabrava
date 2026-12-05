import Foundation

/// The app's settings as a TOML file the person can read, edit and keep in
/// their dotfiles: `$XDG_CONFIG_HOME/elabrava/config.toml`, else
/// `~/.config/elabrava/config.toml`.
///
/// A small subset of TOML: `[section]` headers and `key = value`, where a
/// value is a quoted string, an integer, a number with a fraction, a boolean
/// or a list of strings. That is every setting the app has. A change from the
/// app rewrites one value on its own line, so the person's comments and order
/// stay as they wrote them. The reader is the one of Daftar for macOS
/// (`parham-alvani/notes-mac`, `ConfigFile.swift`), with numbers added.
public struct ConfigFile: Sendable, Equatable {
    public enum Value: Sendable, Equatable {
        case string(String)
        case int(Int)
        case double(Double)
        case bool(Bool)
        case strings([String])

        var toml: String {
            switch self {
            case .string(let text):
                Self.quoted(text)
            case .strings(let list):
                "[" + list.map(Self.quoted).joined(separator: ", ") + "]"
            case .int(let number): String(number)
            case .double(let number): String(number)
            case .bool(let flag): flag ? "true" : "false"
            }
        }

        private static func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
    }

    public private(set) var text: String

    public init(text: String) { self.text = text }

    /// The file's place for an environment: tests give their own.
    public static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let base =
            environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config")
        return base.appending(path: "elabrava/config.toml")
    }

    /// The lines that are not a header, a `key = value` with a value the
    /// reader takes, a comment or blank, as "line 3: size = 14,5". Such a
    /// line's key reads as missing.
    public var unreadable: [String] {
        text.components(separatedBy: "\n").enumerated().compactMap { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || Self.header(trimmed) != nil { return nil }
            if let (_, raw) = Self.assignment(trimmed), Self.value(raw) != nil { return nil }
            return "line \(index + 1): \(trimmed)"
        }
    }

    /// `section.key`, or `key` for the top of the file.
    public subscript(path: String) -> Value? {
        let (section, key) = Self.split(path)
        var current = ""
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let header = Self.header(trimmed) {
                current = header
                continue
            }
            guard current == section, let (name, raw) = Self.assignment(trimmed), name == key else { continue }
            return Self.value(raw)
        }
        return nil
    }

    /// Every key the file sets, as `section.key`, in the file's order.
    public var keys: [String] {
        var current = ""
        var keys: [String] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let header = Self.header(trimmed) {
                current = header
            } else if let (name, _) = Self.assignment(trimmed) {
                keys.append(current.isEmpty ? name : current + "." + name)
            }
        }
        return keys
    }

    public func string(_ path: String) -> String? {
        if case .string(let text) = self[path] { return text }
        return nil
    }

    public func int(_ path: String) -> Int? {
        if case .int(let number) = self[path] { return number }
        return nil
    }

    /// A number, with or without a fraction.
    public func double(_ path: String) -> Double? {
        switch self[path] {
        case .double(let number): number
        case .int(let number): Double(number)
        default: nil
        }
    }

    public func bool(_ path: String) -> Bool? {
        if case .bool(let flag) = self[path] { return flag }
        return nil
    }

    public func strings(_ path: String) -> [String]? {
        if case .strings(let list) = self[path] { return list }
        return nil
    }

    /// Sets one value: in place when the key is there, else at the end of its
    /// section, else in a new section at the end of the file.
    public mutating func set(_ path: String, _ value: Value) {
        let (section, key) = Self.split(path)
        var lines = text.components(separatedBy: "\n")
        var current = ""
        var lastInSection: Int?
        var sectionSeen = section.isEmpty
        if section.isEmpty { lastInSection = -1 }
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let header = Self.header(trimmed) {
                current = header
                if header == section { sectionSeen = true; lastInSection = index }
                continue
            }
            guard current == section else { continue }
            if !trimmed.isEmpty { lastInSection = index }
            if let (name, _) = Self.assignment(trimmed), name == key {
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                let comment = Self.trailingComment(line)
                lines[index] = "\(indent)\(key) = \(value.toml)" + (comment.map { " " + $0 } ?? "")
                text = lines.joined(separator: "\n")
                return
            }
        }
        let entry = "\(key) = \(value.toml)"
        if sectionSeen, let at = lastInSection {
            lines.insert(entry, at: at + 1)
        } else {
            while lines.last?.isEmpty == true { lines.removeLast() }
            // One blank line before a new section, and none at the top of an empty file.
            lines += (lines.isEmpty ? [] : [""]) + ["[\(section)]", entry]
        }
        text = lines.joined(separator: "\n")
        if !text.hasSuffix("\n") { text += "\n" }
    }

    private static func split(_ path: String) -> (String, String) {
        guard let dot = path.lastIndex(of: ".") else { return ("", path) }
        return (String(path[..<dot]), String(path[path.index(after: dot)...]))
    }

    private static func header(_ line: String) -> String? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        return line[line.index(after: line.startIndex)..<end].trimmingCharacters(in: .whitespaces)
    }

    private static func assignment(_ line: String) -> (String, String)? {
        guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { return nil }
        let key = line[..<equals].trimmingCharacters(in: .whitespaces)
        let raw = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        return key.isEmpty ? nil : (key, raw)
    }

    private static func value(_ raw: String) -> Value? {
        // By scalars, so a combining mark after a quote leaves it a quote.
        let scalars = Substring(raw).unicodeScalars
        if scalars.first == "\"" { return string(scalars.dropFirst()).map { .string($0.text) } }
        if scalars.first == "[" {
            // `["a", "b"]`: quoted strings, a comma between them.
            let blank = { (scalar: Unicode.Scalar) in scalar == " " || scalar == "\t" }
            var list: [String] = []
            var rest = scalars.dropFirst().drop(while: blank)
            while rest.first != "]" {
                guard rest.first == "\"", let item = string(rest.dropFirst()) else { return nil }
                list.append(item.text)
                rest = item.rest.drop(while: blank)
                if rest.first == "," { rest = rest.dropFirst().drop(while: blank) } else if rest.first != "]" { return nil }
            }
            return .strings(list)
        }
        let bare = raw.split(separator: "#", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if bare == "true" { return .bool(true) }
        if bare == "false" { return .bool(false) }
        let digits = bare.replacingOccurrences(of: "_", with: "")
        if let number = Int(digits) { return .int(number) }
        // TOML's floats: digits, a dot and an exponent only; no inf or nan.
        if digits.contains("."), digits.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }),
            let number = Double(digits), number.isFinite
        {
            return .double(number)
        }
        return nil
    }

    /// The text of a quoted string whose opening quote is gone, and what
    /// follows its closing quote; nil when it is not closed.
    private static func string(_ raw: Substring.UnicodeScalarView) -> (text: String, rest: Substring.UnicodeScalarView)? {
        var out = String.UnicodeScalarView()
        var escaped = false
        for index in raw.indices {
            let scalar = raw[index]
            if escaped {
                out.append(scalar == "n" ? "\n" : scalar == "t" ? "\t" : scalar)
                escaped = false
            } else if scalar == "\\" {
                escaped = true
            } else if scalar == "\"" {
                return (String(out), raw[raw.index(after: index)...])
            } else {
                out.append(scalar)
            }
        }
        return nil
    }

    /// A `# comment` after the value, outside any quotes.
    private static func trailingComment(_ line: String) -> String? {
        var quoted = false
        var escaped = false
        guard let equals = line.firstIndex(of: "=") else { return nil }
        for index in line[line.index(after: equals)...].indices {
            let ch = line[index]
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == "\"" { quoted.toggle(); continue }
            if ch == "#", !quoted { return String(line[index...]) }
        }
        return nil
    }

    /// The file a new install starts from: every setting, at its default,
    /// with what it does.
    public static let template = """
        # Elabrava. These are all of the app's settings. The app reads this
        # file again when it changes (or with Elabrava › Reload
        # Configuration) and applies it to every window; the scrollback and
        # the shell apply to new tabs. A key that is missing takes its
        # default. At launch a key that is not valid takes its default too;
        # a change with a key that is not valid is not taken at all. Either
        # way the app says which keys are wrong.

        [font]
        # A font family. Empty, or a family that is not installed, is
        # JetBrains Mono, which the app carries; it also carries Maple
        # Mono. Persian and Arabic letters come from Vazir Code and the
        # icons of prompts from Symbols Nerd Font Mono, which the app
        # carries too.
        family = "JetBrains Mono"
        # The size of the text, in points.
        size = 14.0
        # A style of the family for the regular and italic text, such as
        # "Medium" or "Light"; bold text takes the family's Bold. Empty, or
        # a style the family does not have, is its Regular. The app carries
        # Maple Mono's Medium.
        style = ""
        # The height of a line, as a factor of the font's own: 1.1 puts a
        # tenth more space between the lines. From 1.0 to 2.0.
        line_height = 1.0
        # OpenType features of the family: "calt" turns one on, "-calt"
        # off, and "cv04=2" picks a value. The ligatures ("calt", "liga")
        # are off unless the list names them. Empty draws each letter on
        # its own, with none.
        features = []

        [window]
        # The space between the window's edge and the text, in points.
        padding = 12
        # How much the background covers, from 0.0 (none) to 1.0 (all). The
        # text, the cursor and the selection always cover all.
        opacity = 1.0
        # Blur what is under the window, when opacity is below 1.0.
        blur = false

        [terminal]
        # The lines of output a terminal keeps above the screen, for the
        # mouse wheel, the trackpad and Shift-Page Up to scroll back to. 0
        # keeps none.
        scrollback = 10000

        [shell]
        # The program a new tab starts; empty is $SHELL, else /bin/zsh.
        command = ""

        [notifications]
        # Show what a program asks for with OSC 9 or OSC 777 as a macOS
        # notification.
        desktop = true

        [agent]
        # A control socket, so an agent (Claude Code, a script) can open a
        # terminal, type in it and read its screen: `Elabrava ctl` and
        # `Elabrava mcp`. Any program of your user can then drive your shells.
        # A change applies at once: false closes the socket.
        socket = true

        [folders]
        # When a program says "Operation not permitted" because macOS keeps a
        # "no" for Desktop, Documents or Downloads, forget that answer for
        # Elabrava and ask again, so the dialog comes back.
        ask_again = true

        [bell]
        # What a program's bell (^G) does. At most one ring in half a second
        # acts. A short flash of the terminal; with Reduce Motion, a frame
        # that does not fade.
        visual = true
        # The macOS alert sound.
        sound = true
        # For a tab that is not in front: one bounce of the Dock icon, and a
        # bell in the tab's title until you show the tab.
        attention = true

        [agent_status]
        # Take a program's status reports (OSC 7501): a coding agent or a
        # build says it is working, done, blocked on you or failed. The tab's
        # title shows a mark (● working, ✓ done, ✋ asks permission, ❓ asks
        # a question, 🔑 needs a login, ❗ error) and `ctl list` the status.
        enabled = true
        # A notification when a program in a tab that is not in front becomes
        # blocked or done (also needs [notifications] desktop).
        notify = true

        [clipboard]
        # A program in a tab (tmux with set-clipboard on, vim or a shell over
        # ssh) may put text on the clipboard with OSC 52: "allow" or "deny".
        # Up to 1 MiB of text; only the standard clipboard, never X11's
        # selection or primary selection.
        write = "allow"
        # A program may read the clipboard with OSC 52: "deny", "ask" (a
        # sheet on the tab's window asks you each time, and the program gets
        # the text only after you allow it) or "allow". A program that reads
        # the clipboard can send it anywhere, also from another machine.
        read = "deny"
        # Copy a selection as soon as the mouse button goes up.
        copy_on_select = false
        # Show "Copied N characters" in the tab for a moment after a copy.
        notice = false
        # Ask before a paste that could run commands: text with a line end
        # (or a control character) for a program that did not turn on
        # bracketed paste, or text that holds the end of one (ESC [201~).
        # In tmux the active pane's own mode decides.
        paste_protection = true

        [keyboard]
        # Which Option key types as Alt (Meta), so Option-B sends ESC b for
        # the shell and Emacs: "left", "right", "both" or "none". The other
        # Option key keeps macOS's own characters, such as the Persian
        # layout's.
        option_as_alt = "left"

        [links]
        # Hold ⌘ over a link to underline it, and ⌘-click to open it: an OSC 8
        # link a program writes, or an http, https, mailto or file URL in the
        # text. Only http, https and mailto open; a file on this Mac shows in
        # the Finder. false turns off the underline and the click.
        enabled = true

        [mouse]
        # Hide the pointer while you type in a terminal; it shows again when
        # the mouse moves.
        hide_while_typing = true

        [shell_integration]
        # Start zsh with Elabrava's hooks, with no change to your own files:
        # zsh then tells the terminal its folder (a new tab opens there, and
        # `Elabrava ctl list` shows it) and where each prompt and command
        # starts and ends (Command-Up and Command-Down go to the prompts).
        enabled = true
        # A command that runs longer than this, in seconds, and ends while
        # its tab is not in front gives a notification. 0 turns it off.
        notify_after = 10
        # A host you reach with ssh does not know Elabrava's terminfo entry
        # (xterm-elabrava), so zsh's ssh gives it TERM=xterm-256color. true
        # installs the entry in the host's ~/.terminfo with tic on the first
        # connection, and then gives it xterm-elabrava.
        ssh_terminfo = false

        [search]
        # The find bar (Command-F): the colour over each match, and over the
        # current one, which Return and Command-G move from. "#rrggbbaa".
        match = "#f2c46d4d"
        current = "#f2a65ab3"

        [command_output]
        # With the shell integration, each tab keeps its last 100 commands
        # and their output: Edit > Copy Output of Last Command
        # (Option-Command-C), and `Elabrava ctl output`. A thin mark in the
        # left padding shows each prompt, red when its command failed.
        marks = true

        [quick_terminal]
        # A terminal that a global hotkey slides down from the top of the
        # screen with the pointer, and the same hotkey hides; its shell keeps
        # running while it is hidden. Off by default, because the hotkey is
        # taken from every app while Elabrava runs.
        enabled = false
        # Modifiers (ctrl, alt or option, shift, cmd or command), then a key
        # name (f1, space, enter, ...) or one character: "ctrl+`",
        # "cmd+shift+t", "f12". Only f1 to f12 may stand alone; every other
        # key needs ctrl, alt or cmd.
        hotkey = "ctrl+`"
        # The panel's height as a share of the screen's, from 0.1 to 1.0.
        height = 0.4
        # Hide the panel when you click another window or app.
        hide_on_blur = true
        # A tmux session (of tmux's default server) for the panel's terminal
        # to attach to, or make when it does not run; empty for a plain
        # shell. With tmux the panel's work goes on after Elabrava quits.
        tmux_session = ""

        [session]
        # Save the windows and their tabs when Elabrava quits, and open them
        # again at the next launch: each window where it was, each tab with
        # a new shell in its folder (the home folder when the folder is
        # gone). Programs and their output are not kept.
        restore = true

        [tmux]
        # Each tab is a tmux client of one session of tmux's default server,
        # and tmux is as in any terminal: its prefix, status bar, copy mode
        # and popups. At launch a tab opens for each session, in place of
        # [session] restore. ⌘T lists the running sessions, tmuxp's layouts
        # and the hosts of ~/.ssh/config: type to find one, or a new name to
        # make that session. A layout is loaded when its session does not
        # run; a host gets ssh, and tmux there. Closing a tab detaches its
        # client; the session goes on.
        tabs = false
        # The session to make at launch when tmux has none, and the one an
        # ssh tab attaches to on its host (or makes there).
        session = "Main"
        # A tmuxp layout (its file's name without .yaml) that makes the
        # session at launch when no session runs; empty makes a plain one.
        layout = ""
        # A session made while Elabrava runs (by a script, or in another
        # terminal) that no client shows gets a tab behind the one in front.
        follow = true
        # A notification that names a tmux window when its bell rings, or
        # with tmux's monitor-activity or monitor-silence on, when it has
        # output or goes silent, while its session's tab is not in front.
        notify = true

        [images]
        # Show the images a program sends with the kitty graphics protocol,
        # such as `kitty +kitten icat`, `chafa` or `yazi`. false drops every
        # image and tells programs the terminal has none.
        enabled = true
        # The memory the images of one screen may take, in MiB; past it the
        # oldest image goes. A change applies to every terminal at once.
        memory_limit = 320

        [cursor]
        # The cursor's shape: "block", "bar" or "underline". A program may
        # set its own (Neovim's insert mode, zsh's vi mode); a reset goes
        # back to this one. A window that is not in front shows the outline
        # of a block.
        style = "block"
        # Blink the cursor. It stays solid while you type, in a window that
        # is not in front and with Reduce Motion.
        blink = true
        [security]
        # Secure keyboard entry: macOS gives your keys to Elabrava only, so
        # no other app can read them while Elabrava is active. On at launch;
        # Elabrava > Secure Keyboard Entry turns it on or off until you quit.
        secure_input = false
        # Turn it on by itself while the tab in front asks for a password
        # (sudo, ssh, gopass, read -s: the terminal does not echo but reads
        # line by line). A lock shows in the tab's title meanwhile.
        auto_secure_input = true

        [theme]
        # "system" follows the macOS appearance: "Costa Brava Night" when
        # it is dark and "Costa Brava Day" when it is light. "light" and
        # "dark" keep one of them.
        mode = "system"
        # background, foreground, cursor, selection and palette set here,
        # as files from before the light theme have them, change the dark
        # theme only.

        # The colours of each theme. Each is "#rrggbb"; a key that is missing
        # keeps the theme's own colour.
        [theme.dark]
        background = "#0b1a24"
        foreground = "#e8e1d3"
        cursor = "#f2a65a"
        # Over the selected text: "#rrggbbaa", where "aa" is how much it
        # covers (00 none, ff all).
        selection = "#e8d5a859"
        # The 16 colours programs ask for by number: black, red, green,
        # yellow, blue, magenta, cyan, white, then the bright eight. The list
        # stays on one line.
        palette = ["#132835", "#e0605a", "#7cc28a", "#f2c46d", "#4fa3d9", "#c983c9", "#5cc8c0", "#d9d2c5", "#2e4a5c", "#ff7b6e", "#9be0a6", "#ffd98a", "#7cc0f0", "#e6a3e6", "#86e3da", "#fbf7ee"]

        [theme.light]
        background = "#f4ead5"
        foreground = "#0b3a53"
        cursor = "#b4532f"
        selection = "#4fa3d950"
        palette = ["#0b1a24", "#b2382f", "#2b7238", "#875f00", "#1d5f9e", "#8e3f8e", "#16706b", "#6b6255", "#4a5a66", "#ad3229", "#286c35", "#7f5900", "#2766a8", "#9c429b", "#146a65", "#857a6c"]

        """
}
