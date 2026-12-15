import Foundation

/// The app's settings as a TOML file the person can read, edit and keep in
/// their dotfiles: `$XDG_CONFIG_HOME/elabrava/config.toml`, else
/// `~/.config/elabrava/config.toml`.
///
/// A small subset of TOML: `[section]` headers and `key = value`, where a
/// value is a quoted string, an integer, a number with a fraction, a boolean
/// or a list of strings. That is every setting the app has. As in TOML, a
/// key set twice is an error, and only white space or a comment may follow a
/// value or a header. The reader is the one of Daftar for macOS
/// (`parham-alvani/notes-mac`, `ConfigFile.swift`), with numbers added.
public struct ConfigFile: Sendable, Equatable {
    public enum Value: Sendable, Equatable {
        case string(String)
        case int(Int)
        case double(Double)
        case bool(Bool)
        case strings([String])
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
    /// reader takes, a comment or blank, as "line 3: size = 14,5", and
    /// each line that sets a key again. Such a line's key reads as missing,
    /// and so does a key set twice; the keys under a header that cannot be
    /// read belong to no section.
    public var unreadable: [String] {
        var seen: Set<String> = []
        return lines.compactMap { line in
            switch line.kind {
            case .blank, .header: return nil
            case .assignment(let path, let raw):
                guard seen.insert(path).inserted else { return "line \(line.number): \(line.text) (set again)" }
                if Self.value(raw) != nil { return nil }
            case .other: break
            }
            return "line \(line.number): \(line.text)"
        }
    }

    /// `section.key`, or `key` for the top of the file; nil also for a key
    /// the file sets twice.
    public subscript(path: String) -> Value? {
        let raws = lines.compactMap { line -> String? in
            guard case .assignment(path, let raw) = line.kind else { return nil }
            return raw
        }
        guard raws.count == 1, let raw = raws.first else { return nil }
        return Self.value(raw)
    }

    /// Every key the file sets, as `section.key`, in the file's order.
    public var keys: [String] {
        lines.compactMap { line in
            guard case .assignment(let path, _) = line.kind else { return nil }
            return path
        }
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

    /// One line of the file, read.
    private struct Line {
        enum Kind {
            case blank
            case header
            /// `section.key` (no section: `key`; under a header that cannot
            /// be read: a path no setting has) and the raw value.
            case assignment(String, String)
            case other
        }

        var number: Int
        /// The line without white space at its ends.
        var text: String
        var kind: Kind
    }

    private var lines: [Line] {
        var section: String? = ""
        return text.components(separatedBy: "\n").enumerated().map { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let kind: Line.Kind
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                kind = .blank
            } else if trimmed.hasPrefix("[") {
                section = Self.header(trimmed)
                kind = section == nil ? .other : .header
            } else if let (key, raw) = Self.assignment(trimmed) {
                // A key under a header that cannot be read matches no path:
                // a path never starts with a space.
                kind = .assignment(section.map { $0.isEmpty ? key : $0 + "." + key } ?? " " + key, raw)
            } else {
                kind = .other
            }
            return Line(number: index + 1, text: trimmed, kind: kind)
        }
    }

    /// The name of a `[section]` header, with nothing but white space or a
    /// comment after it.
    private static func header(_ line: String) -> String? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]"),
            isEnd(line[line.index(after: end)...].unicodeScalars)
        else { return nil }
        let name = line[line.index(after: line.startIndex)..<end].trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.contains("[") ? nil : name
    }

    /// Whether what follows a value or a header is only white space or a
    /// comment.
    private static func isEnd(_ rest: Substring.UnicodeScalarView) -> Bool {
        let rest = rest.drop { $0 == " " || $0 == "\t" }
        return rest.isEmpty || rest.first == "#"
    }

    /// A key and its raw value. A key in double quotes, as TOML writes one
    /// (`"cmd+=" = "…"` in `[keybindings]`), may hold `=`, `#`, `[` and
    /// the string escapes; a bare key runs to the first `=`.
    private static func assignment(_ line: String) -> (String, String)? {
        let scalars = Substring(line).unicodeScalars
        if scalars.first == "\"" {
            guard let key = string(scalars.dropFirst()), !key.text.isEmpty else { return nil }
            let rest = key.rest.drop { $0 == " " || $0 == "\t" }
            guard rest.first == "=" else { return nil }
            return (key.text, String(String.UnicodeScalarView(rest.dropFirst())).trimmingCharacters(in: .whitespaces))
        }
        guard let equals = line.firstIndex(of: "=") else { return nil }
        let key = line[..<equals].trimmingCharacters(in: .whitespaces)
        let raw = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        return key.isEmpty ? nil : (key, raw)
    }

    private static func value(_ raw: String) -> Value? {
        // By scalars, so a combining mark after a quote leaves it a quote.
        let scalars = Substring(raw).unicodeScalars
        if scalars.first == "\"" || scalars.first == "'" {
            guard let string = quoted(scalars), isEnd(string.rest) else { return nil }
            return .string(string.text)
        }
        if scalars.first == "[" {
            // `["a", 'b']`: quoted strings, a comma between them.
            let blank = { (scalar: Unicode.Scalar) in scalar == " " || scalar == "\t" }
            var list: [String] = []
            var rest = scalars.dropFirst().drop(while: blank)
            while rest.first != "]" {
                guard let item = quoted(rest) else { return nil }
                list.append(item.text)
                rest = item.rest.drop(while: blank)
                if rest.first == "," { rest = rest.dropFirst().drop(while: blank) } else if rest.first != "]" { return nil }
            }
            return isEnd(rest.dropFirst()) ? .strings(list) : nil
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

    /// A basic string (`"…"`, with escapes) or a literal one (`'…'`, TOML's,
    /// with none: a regular expression's `\d` stays as it is) at the start of
    /// `raw`, and what follows it; nil for anything else.
    private static func quoted(_ raw: Substring.UnicodeScalarView) -> (text: String, rest: Substring.UnicodeScalarView)? {
        switch raw.first {
        case "\"": return string(raw.dropFirst())
        case "'":
            let body = raw.dropFirst()
            guard let end = body.firstIndex(of: "'") else { return nil }
            let text = body[..<end]
            guard !text.contains(where: { $0 == "\n" || $0 == "\r" }) else { return nil }
            return (String(String.UnicodeScalarView(text)), body[body.index(after: end)...])
        default: return nil
        }
    }

    /// The text of a quoted string whose opening quote is gone, and what
    /// follows its closing quote; nil when it is not closed or an escape
    /// names no character. The escapes are TOML's, with `\u{…}` too: `\n`,
    /// `\t`, `\r`, `\e` (ESC), `\b`, `\f`, `\"`, `\\`, `\xHH`, `\uHHHH`,
    /// `\UHHHHHHHH` and `\u{H…}` (one to six digits). A backslash before
    /// another character keeps that character, as the reader always did.
    private static func string(_ raw: Substring.UnicodeScalarView) -> (text: String, rest: Substring.UnicodeScalarView)? {
        var out = String.UnicodeScalarView()
        var index = raw.startIndex
        while index < raw.endIndex {
            let scalar = raw[index]
            index = raw.index(after: index)
            if scalar == "\"" { return (String(out), raw[index...]) }
            guard scalar == "\\" else {
                out.append(scalar)
                continue
            }
            guard index < raw.endIndex else { return nil }
            let escape = raw[index]
            index = raw.index(after: index)
            switch escape {
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "r": out.append("\r")
            case "e": out.append("\u{1B}")
            case "b": out.append("\u{08}")
            case "f": out.append("\u{0C}")
            case "x", "u", "U":
                guard let (character, end) = codePoint(escape, raw[index...]) else { return nil }
                out.append(character)
                index = end
            default: out.append(escape)
            }
        }
        return nil
    }

    /// The character of a `\x`, `\u` or `\U` escape whose digits start
    /// `raw`, and where the escape ends.
    private static func codePoint(_ escape: Unicode.Scalar, _ raw: Substring.UnicodeScalarView) -> (
        Unicode.Scalar, Substring.UnicodeScalarView.Index
    )? {
        let digits: Substring.UnicodeScalarView
        let end: Substring.UnicodeScalarView.Index
        if escape == "u", raw.first == "{" {
            guard let close = raw.firstIndex(of: "}") else { return nil }
            digits = raw[raw.index(after: raw.startIndex)..<close]
            guard (1...6).contains(digits.count) else { return nil }
            end = raw.index(after: close)
        } else {
            let count = escape == "x" ? 2 : escape == "u" ? 4 : 8
            guard raw.count >= count else { return nil }
            end = raw.index(raw.startIndex, offsetBy: count)
            digits = raw[..<end]
        }
        guard digits.allSatisfy(\.properties.isASCIIHexDigit),
            let value = UInt32(String(String.UnicodeScalarView(digits)), radix: 16),
            let character = Unicode.Scalar(value)
        else { return nil }
        return (character, end)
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
        # The thin bar at the right edge that shows where the screen is in
        # the history: "auto" shows it while you read the history and for a
        # second after a scroll or the pointer near the edge, "always"
        # whenever there is history, "never" not at all. Drag its knob to
        # scroll; a click above or below the knob moves a screen.
        scrollbar = "auto"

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
        # A command of your own for every notice Elabrava would show, also
        # when macOS refuses it: forward notices to your phone (ntfy,
        # Telegram). It runs through /bin/sh -c and gets the notice only in
        # ELABRAVA_NOTICE_TITLE, _BODY, _KIND, _TAB and _PANE; never put
        # them in the command yourself. Killed after 10 seconds. Empty is off.
        command = ""
        # "away": only while the screen is locked or after away_after
        # seconds with no input; "always": for every notice.
        command_when = "away"
        # Seconds with no keyboard or mouse input that count as away, 10 to
        # 86400.
        away_after = 300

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
        # An item in the menu bar that counts the programs that are blocked,
        # failed, working or done (✋ 2 ● 1), with a menu of them; picking
        # one shows its tab (and its tmux pane). Hidden while none reports.
        # Window › Agents… (⌥⌘A) lists them either way.
        menu_bar = false
        # One more notification when a program stays blocked this many
        # seconds, as "Still waiting: …"; once for each thing it asks.
        # 0 for none, else 60 to 86400.
        remind_after = 0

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

        [keybindings]
        # Your own keys, one per line: "chord" = "action". A chord is
        # modifiers (cmd, ctrl, alt or opt, shift), then a key name (enter,
        # tab, escape, space, up, pageup, f1 ...) or one character of a US
        # keyboard, which stays the same key with a Persian input source:
        # "cmd+shift+]". A binding comes before the menus and the program.
        # The actions:
        #   "text:..."  types the text; \\e (ESC), \\n, \\r, \\t, \\x1b, \\u{...}
        #   "keys:ctrl+a c"  presses these keys, as the keyboard would
        #   "menu:Window > Move Tab to New Window"  runs a menu item (or a
        #     selector, such as "menu:selectNextTab:")
        #   "tmux:split-window -h"  runs a tmux command in the tab's tmux
        #     client, at its active pane; nothing in a tab without tmux
        #   "none"  takes the key from the menus, so the program gets it
        # Any key may be bound, also ⌘Q and ⌘W. For example:
        # "cmd+d" = "tmux:split-window -h"
        # "cmd+k" = "none"

        [links]
        # Hold ⌘ over a link to underline it, and ⌘-click to open it: an OSC 8
        # link a program writes, or an http, https, mailto or file URL in the
        # text. Only http, https and mailto open; a file on this Mac shows in
        # the Finder. false turns off the underline and the click.
        enabled = true
        # The editor that ⌘-click on a file with a line (src/a.rs:12:5, as
        # compilers print it) and Shift on its hint open it in, such as
        # "nvim +{line} {file}" or "code --goto {file}:{line}:{column}". The
        # line is split into words as a shell does ('…', "…" and \\ quote),
        # with nothing expanded; then {file}, {line} and {column} are filled
        # in each word. It runs in a new tab beside, or in a new tmux window
        # of a tmux tab's session. Empty shows the file in the Finder.
        editor = ""
        # Text that names something on the web without its URL becomes a
        # link too (⌘-click, the underline and Edit > Hints). Each rule is a
        # regular expression, a space and an http or https URL, where $0 is
        # the whole match and $1 to $9 its groups; the first rule that
        # matches some text takes it. Single quotes keep \\ as it is:
        #   'infrastructure #(\\d+) https://github.com/acme/infrastructure/issues/$1'
        #   '\\b([A-Z][A-Z0-9]+-\\d+)\\b https://acme.atlassian.net/browse/$1'
        #   '\\b([\\w.-]+/[\\w.-]+)#(\\d+)\\b https://github.com/$1/issues/$2'
        rules = []

        [hints]
        # Edit > Hints (⇧⌘H) puts a label over each URL, file, git hash and
        # IP address on the screen. Type a label to copy its text, or type
        # it with Shift to open it (a file with a line in the editor above)
        # or to paste it. The labels' keys, two letters or more, each once:
        alphabet = "asdfghjkl"
        # More regular expressions whose matches get a label; one with a
        # group gives the group's text. The list stays on one line, and a
        # backslash is written twice, for example:
        # patterns = ["[A-Z]+-\\\\d+", "sha256:([0-9a-f]{64})"]
        patterns = []

        [mouse]
        # Hide the pointer while you type in a terminal; it shows again when
        # the mouse moves.
        hide_while_typing = true

        [shell_integration]
        # Start zsh, bash and fish with Elabrava's hooks, with no change to
        # your own files: the shell then tells the terminal its folder (a new
        # tab opens there, and `Elabrava ctl list` shows it) and where each
        # prompt and command starts and ends (Command-Up and Command-Down go
        # to the prompts).
        enabled = true
        # A command that runs longer than this, in seconds, and ends while
        # its tab is not in front gives a notification. 0 turns it off.
        notify_after = 10
        # A host you reach with ssh does not know Elabrava's terminfo entry
        # (xterm-elabrava), so the shell's ssh gives it TERM=xterm-256color. true
        # installs the entry in the host's ~/.terminfo with tic on the first
        # connection, and then gives it xterm-elabrava.
        ssh_terminfo = false
        # A click on what you type at the prompt moves the shell's cursor
        # there (it sends the arrow keys). Not while a program runs, in a
        # full-screen program, or in a tmux tab.
        click_moves_cursor = true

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
        # Each finished command is a block: with the pointer over it, a bar
        # beside it shows its rows, green or red by its exit status. A click
        # on the bar, or a right click in the block, gives a menu: copy the
        # command, the output or both, copy it as Markdown, select the
        # output, run it again, ask an agent. A program that asked for the
        # mouse gets the right click instead (Option-right-click is ours).
        blocks = true
        # The agent that Ask Agent runs in a new tab beside it, with one
        # argument: a question with the block in Markdown, such as "claude".
        # Empty hides Ask Agent.
        agent = ""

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
        # With tmux_session, a session for each project: the scratch pad
        # shows "<tmux_session>-<session>" for the tmux session of the tab
        # in front (or "-<folder name>" for a tab with no tmux), made in
        # that tab's folder, and these sessions get no tab of their own.
        per_project = false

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
        # This Mac's layout: the file named after its host name (as
        # `hostname -s` gives it) in tmuxp's folder, or in its hosts folder
        # (~/.config/tmuxp/hosts/<host>.yaml). When there is one, it makes
        # the session at launch in place of layout, and ⌘T lists it first,
        # marked "this Mac". false: layout only.
        host_layout = true
        # tmux's default server runs under Elabrava's launch agent (System
        # Settings › General › Login Items lists it), not under the tab that
        # started it, so the programs in tmux keep Elabrava's access to
        # Documents, Desktop and Downloads after Elabrava quits or is
        # upgraded. It applies while Elabrava uses tmux (tabs, or a
        # [quick_terminal] tmux_session), and only the copy in /Applications
        # registers the agent. A server that runs already keeps going, with
        # a banner at launch: it moves to the agent when it ends (tmux
        # kill-server).
        launch_agent = true
        # ⌘T's lines: an icon and a colour for each. Each rule is
        # "kind:pattern icon" or "kind:pattern icon colour", and the first
        # that matches a line decides. The kinds: session (by its name),
        # layout (by its file's name or its session), host (an ssh host) and
        # shell. The pattern is as in [tab_colors] (* any text, ? one
        # character). The icon is one word: an emoji, the name of an SF
        # Symbol (server.rack, house.fill; see the SF Symbols app) or the
        # path of an image file, such as a logo (~/Pictures/logo.png). The
        # colour is as in [tab_colors]. Without a colour, a line takes its
        # tab's colour from [tab_colors], else its kind's own.
        # picker = ["layout:main house.fill", "host:prod-* server.rack red", "session:hatchup* 🐣 #f5a97f"]
        picker = []
        # A session made while Elabrava runs (by a script, or in another
        # terminal) that no client shows gets a tab behind the one in front.
        follow = true
        # A notification that names a tmux window when its bell rings, or
        # with tmux's monitor-activity or monitor-silence on, when it has
        # output or goes silent, while its session's tab is not in front.
        notify = true
        # When ssh loses an ssh tab's connection (exit 255), the tab stays,
        # and tmux's session waits on the host. "ask": Return connects again,
        # Escape closes. "auto": Elabrava connects again by itself, at once
        # when the network comes back or the Mac wakes, else after 2, 5, 10,
        # 30 and then every 60 seconds, for 30 minutes. "off": the tab closes.
        reconnect = "ask"
        # The ssh agent keeps working in tmux. Here, a client with no agent
        # (an ssh login into this Mac) no longer takes SSH_AUTH_SOCK from
        # the sessions. On a host, when your ssh config forwards the agent
        # (ForwardAgent), an ssh tab links ~/.ssh/elabrava/agent-<session>.sock
        # on the host to the forwarded agent at each connection and gives
        # the session that link, so panes keep the agent after a reconnect.
        # A shell with the shell integration takes the session's agent again
        # at a prompt when its own is gone. false changes nothing.
        ssh_agent = true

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

        [secrets]
        # gpg's pinentry (pinentry-elabrava), sudo's and ssh's askpass
        # (elabrava-askpass) and Edit > Fill Password ask in a panel over
        # the tab that needs the secret. Save a secret in the login keychain
        # when you tick the panel's box, and use a saved one after Touch ID
        # or your Mac's password. Off: nothing is saved or read, and Fill
        # Password is not in the menu.
        keychain = true
        # Give each tab SUDO_ASKPASS and, when it has none, SSH_ASKPASS,
        # both naming elabrava-askpass, so "sudo -A" asks in the panel.
        askpass = true

        [tab_colors]
        # A colour for each tab, so you tell them apart at a glance. Each
        # rule is "kind:pattern colour", and the first that matches colours
        # the tab. The kinds: host (the ssh host the tab is on), session
        # (its tmux session), folder (the shell's folder on this Mac) and
        # title (its title). In a pattern * is any text and ? one
        # character, case ignored; in a folder * stays in one folder's
        # name, ** crosses folders, ~ is your home, and "~/work/**" is
        # ~/work and every folder in it. A colour is "#rgb", "#rrggbb" or
        # a colour of the theme, which follows light and dark: black, red,
        # green, yellow, blue, magenta, cyan, white, or bright-red and so
        # on. The list stays on one line, for example:
        # rules = ["host:prod-* #e5484d", "session:Main #fd9720", "folder:~/work/** blue"]
        rules = []
        # Where the colour shows: "strip" (a thin line under the tab bar),
        # "title" (a coloured square before the tab's title, which the tab
        # bar shows) or "both".
        style = "both"
        # A program may colour its own tab with iTerm2's OSC 6 when no rule
        # does.
        from_programs = true
        # An icon at the right end of each tab in the tab bar, as ⌘T's list
        # shows it (a host, a tmux session or a shell; [tmux] picker's
        # rules choose it), in the tab's colour. It also shows what a
        # program waits for, a finished or failed agent, and the progress
        # as a ring, so while the tab bar shows these and the colour's
        # square leave the title. false keeps them in the title.
        icons = true

        [theme]
        # "system" follows the macOS appearance: "Costa Brava Night" when
        # it is dark and "Costa Brava Day" when it is light. "light" and
        # "dark" keep one of them.
        mode = "system"
        # background, foreground, cursor, selection and palette set here,
        # as files from before the light theme have them, change the dark
        # theme only. So do name and file here.

        # A theme file in Ghostty's format over each theme: name = "Nord"
        # looks in ~/.config/elabrava/themes, then ~/.config/ghostty/themes,
        # then the themes of /Applications/Ghostty.app; file = "~/x.theme"
        # is a path (relative to this folder). A colour the file does not
        # set keeps the theme's own. The colour keys below come after the
        # file: remove those the file should set. The app reads the file
        # again when it changes. Empty is no theme file.
        #
        # The colours of each theme. Each is "#rrggbb"; a key that is missing
        # keeps the theme's own colour.
        [theme.dark]
        name = ""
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
        name = ""
        background = "#f4ead5"
        foreground = "#0b3a53"
        cursor = "#b4532f"
        selection = "#4fa3d950"
        palette = ["#0b1a24", "#b2382f", "#2b7238", "#875f00", "#1d5f9e", "#8e3f8e", "#16706b", "#6b6255", "#4a5a66", "#ad3229", "#286c35", "#7f5900", "#2766a8", "#9c429b", "#146a65", "#857a6c"]

        """
}
