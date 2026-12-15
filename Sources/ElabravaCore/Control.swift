import Foundation

/// The control socket's protocol: JSON Lines, one request per line and one
/// response per line, each response with its request's `id`.
///
///     {"id":1,"method":"send","params":{"tab":1,"text":"ls\r"}}
///     {"id":1,"result":{}}
///     {"id":2,"method":"screen","params":{"tab":9}}
///     {"id":2,"error":{"code":"no_such_tab","message":"There is no tab 9."}}
///
/// A tab is one terminal, named by an integer the app never gives twice.
/// It is a native tab of a window; `open` adds one to the window in front,
/// or with `window` makes a new window for it.
public enum Control {
    /// The longest a `wait` may take.
    public static let longestWait = 60_000
    /// The wait when a `wait` names none.
    public static let defaultWait = 10_000
    /// How long an `ask` waits for a click when it names no time: below
    /// the 40 seconds the Claude Code plugin gives its PermissionRequest hook.
    public static let defaultAsk = 25_000

    /// What a request asks for, its parameters checked.
    public enum Call: Sendable, Equatable {
        case list
        /// A tab beside the tab in front, or in a new window when `window`.
        case open(command: String?, directory: String?, window: Bool)
        case send(tab: Int, text: String)
        case keys(tab: Int, keys: [KeyChord])
        case screen(tab: Int)
        case wait(tab: Int, pattern: Pattern, timeoutMilliseconds: Int)
        case close(tab: Int)
        /// Every match of `text`; `show` also opens the tab's find bar with it.
        /// `regex`: `text` is a regular expression (`SearchQuery`).
        case search(tab: Int, text: String, show: Bool, regex: Bool)
        case links(tab: Int)
        /// Reads the config file again and applies it to every window.
        case reload
        /// One step of the tab's font size, as ⌘+, ⌘− and ⌘0 take.
        case zoom(tab: Int, step: FontZoom.Step)
        /// The quick terminal (`QuickTerminal`): show, hide, toggle or tell.
        case quick(QuickTerminal.Action)
        /// A finished command's output: 0 is the last one, 1 the one before;
        /// only its last `lines` lines when `lines` is given.
        case output(tab: Int, index: Int, lines: Int?)
        /// The tab's recent commands, and the one that runs.
        case commands(tab: Int)
        /// The command palette's items for `text`, best first, in the
        /// tab's window; `show` true also opens the palette with the text,
        /// false closes it.
        case palette(tab: Int, text: String, show: Bool?)
        /// Help › Keyboard Shortcuts over a tab: by its id, or by the pid of
        /// the tmux client it runs (`#{client_pid}`), so tmux's own key can
        /// open it over the tab that pressed it.
        case help(HelpTarget)
        /// `[tmux] tabs`: shows the tab of a tmux session, a tmuxp layout's
        /// session or an ssh host, and opens one when there is none.
        case session(SessionTarget)
        /// A program status report (OSC 7501) for a tab, from a program that
        /// cannot send it on the screen: a hook of an agent in a tmux pane,
        /// whose tab is the one whose client shows the pane's session.
        case status(StatusTarget, report: String)
        /// A permission request (`state=blocked:kind=permission`, the record
        /// `id`) written as `status` writes it; the answer waits for a click
        /// on Allow or Deny of its notification (`PermissionAsks`), at most
        /// the time given. With `always`, the rule its Always Allow keeps.
        case ask(StatusTarget, report: String, id: String, always: String?, timeoutMilliseconds: Int)
        /// Every program status record of every tab, the most urgent first
        /// (`Agents`), with the window of each tmux pane.
        case agents
        /// A reply to the agent of a tmux pane that has a record: the text,
        /// cleaned (`AgentReply.cleaned`), and Enter, sent to the pane as the
        /// agents view sends it; `host` names a pane of a host's tab.
        case reply(pane: String, host: String?, text: String)
        /// The tab's colour, over the rules of `[tab_colors]`; nil gives
        /// the tab back to the rules.
        case color(tab: Int, color: TabColors.Color?)
        /// The hints of the tab's viewport, with their labels, as Edit ›
        /// Hints would show them; nothing shows.
        case hints(tab: Int)
        /// The whole history and screen of the tab, as plain text, HTML or
        /// VT (`Export`): in the answer, or written to the file `path`.
        case history(tab: Int, format: Export.Format, path: String?)
        /// A secret, a confirmation or a message from the person, in the
        /// secret panel over the tab that asks (`SecretRequest`); the answer
        /// waits for the person or the request's time.
        case secret(SecretRequest)
        /// Deletes a request's saved secret (`SecretKey`).
        case forget(SecretKey)

        public var tab: Int? {
            switch self {
            case .status(.tab(let tab), _), .ask(.tab(let tab), _, _, _, _), .help(.tab(let tab)): tab
            // A secret's tab is a hint: a request for a closed tab goes to the tab in front.
            case .list, .open, .reload, .quick, .session, .status, .ask, .agents, .reply, .help, .secret, .forget: nil
            case .send(let tab, _), .keys(let tab, _), .screen(let tab), .wait(let tab, _, _), .close(let tab),
                .search(let tab, _, _, _), .links(let tab), .zoom(let tab, _), .output(let tab, _, _), .commands(let tab),
                .palette(let tab, _, _), .color(let tab, _), .hints(let tab), .history(let tab, _, _):
                tab
            }
        }
    }

    /// What `session` shows: exactly one of its `name`, `layout` and `host`.
    public enum SessionTarget: Sendable, Equatable {
        /// A session of tmux's default server, made when it does not run.
        case name(String)
        /// A tmuxp layout, by its file's name without the extension.
        case layout(String)
        /// A host of ssh's config, with tmux on it.
        case host(String)
    }

    /// The tab of `help`: by its id, or by the pid of its program, a tmux
    /// client.
    public enum HelpTarget: Sendable, Equatable {
        case tab(Int)
        case client(Int32)
    }

    /// The tab of `status`: by its id, or by a tmux pane (`%3`, as
    /// `$TMUX_PANE` gives it) of the default server.
    public enum StatusTarget: Sendable, Equatable {
        case tab(Int)
        case pane(String)
    }

    /// The body of an OSC 7501 report: `state`, then each key that is
    /// given, with `title` and `msg` in base64 as the protocol has them.
    static func statusReport(
        state: String, kind: String?, progress: Int?, id: String?, app: String?, title: String?, message: String?
    ) -> String {
        var pairs = ["state=\(state)"]
        if let kind { pairs.append("kind=\(kind)") }
        if let progress { pairs.append("progress=\(progress)") }
        if let id { pairs.append("id=\(id)") }
        if let app { pairs.append("app=\(app)") }
        if let title { pairs.append("title=\(Data(title.utf8).base64EncodedString())") }
        if let message { pairs.append("msg=\(Data(message.utf8).base64EncodedString())") }
        return pairs.joined(separator: ":")
    }

    /// What `wait` waits for on the screen.
    public enum Pattern: Sendable, Equatable {
        case text(String)
        /// Compiled once, in `parse` (`compiled`).
        case regex(NSRegularExpression)
        /// The tab's program status (`AgentStatusWatch.current`) is in this
        /// state; `clear` stands for no status.
        case status(AgentReport.State)

        /// Whether the screen's lines or the tab's program status match.
        public func matches(_ lines: [String], status: AgentReport?) -> Bool {
            guard case .status(let state) = self else { return matches(lines) }
            return (status?.state ?? .clear) == state
        }

        /// The longest `regex` that `wait` takes, in characters.
        public static let longestRegex = 1000
        /// The longest one look for a regex may take, in seconds: it runs on
        /// the main queue after each output chunk, and a pattern that
        /// backtracks without end must not hold the app.
        public static let regexBudget = 0.05

        /// A regex for `wait`, with `^` and `$` at each line; one that is too
        /// long or does not compile is a bad request.
        public static func compiled(_ source: String) throws(Failure) -> Pattern {
            guard source.count <= longestRegex else {
                throw Failure(.badRequest, "`regex` is at most \(longestRegex) characters.")
            }
            guard let regex = try? NSRegularExpression(pattern: source, options: [.anchorsMatchLines]) else {
                throw Failure(.badRequest, "`regex` does not compile.")
            }
            return .regex(regex)
        }

        /// Whether the screen's lines, joined with newlines, hold it. A regex
        /// look that takes longer than `regexBudget` stops and matches
        /// nothing; the next output looks again.
        public func matches(_ lines: [String]) -> Bool {
            let screen = lines.joined(separator: "\n")
            switch self {
            case .text(let text):
                return screen.contains(text)
            case .status:
                return false
            case .regex(let regex):
                let deadline = ProcessInfo.processInfo.systemUptime + Self.regexBudget
                var found = false
                regex.enumerateMatches(
                    in: screen, options: [.reportProgress], range: NSRange(screen.startIndex..., in: screen)
                ) { result, _, stop in
                    if result != nil {
                        found = true
                        stop.pointee = true
                    } else if ProcessInfo.processInfo.systemUptime > deadline {
                        stop.pointee = true
                    }
                }
                return found
            }
        }
    }

    /// The fixed error codes.
    public enum Code: String, Sendable {
        case noSuchTab = "no_such_tab"
        case badRequest = "bad_request"
        case timeout
        /// `reload` found a problem in the config file and kept the settings.
        case badConfig = "bad_config"
        /// `output` asked for a command the tab has not kept.
        case noSuchCommand = "no_such_command"
        /// `output` cannot read the output while a full-screen program
        /// shows the alternate screen.
        case alternateScreen = "alternate_screen"
        /// `reply` named a pane that has no agent's record.
        case noSuchAgent = "no_such_agent"
        /// `reply`'s tmux failed, did not answer or cannot be asked.
        case notSent = "not_sent"
        /// `history` without `path` is above `Export.maxAnswerBytes`.
        case tooLarge = "too_large"
        /// `history` could not write its file.
        case notWritten = "not_written"
    }

    public struct Failure: Error, Sendable, Equatable {
        public var code: Code
        public var message: String

        public init(_ code: Code, _ message: String) {
            self.code = code
            self.message = message
        }
    }

    public struct Request: Sendable, Equatable {
        public var id: JSON
        public var call: Call
    }

    /// One line read as a request. A line that is not a request gives the
    /// error response to write back, with the line's `id` when it has one.
    public static func parse(_ line: String) -> Result<Request, Response> {
        guard let message = JSON(line: line), message.object != nil else {
            return .failure(Response(id: .null, error: Failure(.badRequest, "A request is one JSON object on one line.")))
        }
        let id = message["id"] ?? .null
        do {
            return .success(Request(id: id, call: try call(message["method"]?.string, message["params"] ?? [:])))
        } catch {
            return .failure(Response(id: id, error: error))
        }
    }

    static func call(_ method: String?, _ params: JSON) throws(Failure) -> Call {
        guard params.object != nil else { throw Failure(.badRequest, "`params` is an object.") }
        func tab() throws(Failure) -> Int {
            guard let tab = params["tab"]?.int else { throw Failure(.badRequest, "`tab` is an integer.") }
            return tab
        }
        func string(_ key: String) throws(Failure) -> String? {
            guard let value = params[key], value != .null else { return nil }
            guard let text = value.string else { throw Failure(.badRequest, "`\(key)` is a string.") }
            return text
        }
        func flag(_ key: String) throws(Failure) -> Bool? {
            switch params[key] {
            case nil, .null?: return nil
            case .bool(let flag)?: return flag
            default: throw Failure(.badRequest, "`\(key)` is true or false.")
            }
        }
        switch method {
        case "list":
            return .list
        case "open":
            return .open(command: try string("command"), directory: try string("directory"), window: try flag("window") ?? false)
        case "send":
            guard let text = try string("text") else { throw Failure(.badRequest, "`send` needs `text`.") }
            return .send(tab: try tab(), text: text)
        case "keys":
            guard let names = params["keys"]?.array, !names.isEmpty else {
                throw Failure(.badRequest, "`keys` is a list of key names, such as [\"ctrl+c\"].")
            }
            var chords: [KeyChord] = []
            for name in names {
                guard let chord = name.string.flatMap(KeyChord.init(named:)) else {
                    throw Failure(.badRequest, "\(name.line) is not a key name. \(keyNames)")
                }
                chords.append(chord)
            }
            return .keys(tab: try tab(), keys: chords)
        case "screen":
            return .screen(tab: try tab())
        case "wait":
            let pattern: Pattern
            switch (try string("text"), try string("regex"), try string("status")) {
            case (let text?, nil, nil) where !text.isEmpty:
                pattern = .text(text)
            case (nil, nil, let status?):
                guard let state = status == "none" ? .clear : AgentReport.State(rawValue: status), status != "clear" else {
                    throw Failure(.badRequest, "`status` is one of idle, working, done, blocked, error and none.")
                }
                pattern = .status(state)
            case (nil, let regex?, nil):
                pattern = try Pattern.compiled(regex)
            default:
                throw Failure(.badRequest, "`wait` needs one of `text`, `regex` and `status`.")
            }
            let timeout = params["timeout_ms"].map(\.int) ?? defaultWait
            guard let timeout, (0...longestWait).contains(timeout) else {
                throw Failure(.badRequest, "`timeout_ms` is an integer from 0 to \(longestWait).")
            }
            return .wait(tab: try tab(), pattern: pattern, timeoutMilliseconds: timeout)
        case "close":
            return .close(tab: try tab())
        case "search":
            guard let text = try string("text"), !text.isEmpty else { throw Failure(.badRequest, "`search` needs `text`.") }
            let regex = try flag("regex") ?? false
            if regex, let problem = SearchQuery(text, regex: true).problem { throw Failure(.badRequest, problem) }
            return .search(tab: try tab(), text: text, show: try flag("show") ?? false, regex: regex)
        case "links":
            return .links(tab: try tab())
        case "hints":
            return .hints(tab: try tab())
        case "agents":
            return .agents
        case "reply":
            guard let pane = try string("pane"), AgentReply.arguments(pane: pane, text: "") != nil else {
                throw Failure(.badRequest, "`reply` needs `pane`, a tmux pane such as %3.")
            }
            let host = try string("host")
            if let host, host.trimmingCharacters(in: .whitespaces).isEmpty {
                throw Failure(.badRequest, "`host` is not empty.")
            }
            guard let text = try string("text").flatMap(AgentReply.cleaned) else {
                throw Failure(.badRequest, "`reply` needs `text` with more than spaces and control characters.")
            }
            return .reply(pane: pane, host: host, text: text)
        case "reload":
            return .reload
        case "zoom":
            guard let step = try string("step").flatMap(FontZoom.Step.init(rawValue:)) else {
                throw Failure(.badRequest, "`step` is \"in\", \"out\" or \"reset\".")
            }
            return .zoom(tab: try tab(), step: step)
        case "quick":
            let name = try string("action") ?? QuickTerminal.Action.status.rawValue
            guard let action = QuickTerminal.Action(rawValue: name) else {
                let names = QuickTerminal.Action.allCases.map(\.rawValue).joined(separator: ", ")
                throw Failure(.badRequest, "`action` is one of \(names).")
            }
            return .quick(action)
        case "output":
            let index = params["index"].map(\.int) ?? 0
            guard let index, index >= 0 else { throw Failure(.badRequest, "`index` is an integer from 0, the last command.") }
            var lines: Int?
            if let value = params["lines"], value != .null {
                guard let count = value.int, count > 0 else {
                    throw Failure(.badRequest, "`lines` is an integer from 1, the last lines to give.")
                }
                lines = count
            }
            return .output(tab: try tab(), index: index, lines: lines)
        case "commands":
            return .commands(tab: try tab())
        case "history":
            let name = try string("format") ?? Export.Format.plain.rawValue
            guard let format = Export.Format(rawValue: name) else {
                let names = Export.Format.allCases.map(\.rawValue).joined(separator: ", ")
                throw Failure(.badRequest, "`format` is one of \(names).")
            }
            let path = try string("path")
            if let path, !path.hasPrefix("/") || path.hasSuffix("/") {
                throw Failure(.badRequest, "`path` is the absolute path of a file: \(path).")
            }
            return .history(tab: try tab(), format: format, path: path)
        case "palette":
            return .palette(tab: try tab(), text: try string("text") ?? "", show: try flag("show"))
        case "help":
            if let value = params["client"], value != .null {
                guard let pid = value.int, pid > 0, let client = Int32(exactly: pid) else {
                    throw Failure(.badRequest, "`client` is a process id, as tmux's #{client_pid} gives it.")
                }
                return .help(.client(client))
            }
            return .help(.tab(try tab()))
        case "session":
            let given = try [
                string("name").map(SessionTarget.name), string("layout").map(SessionTarget.layout),
                string("host").map(SessionTarget.host),
            ].compactMap(\.self)
            guard given.count == 1, let target = given.first else {
                throw Failure(.badRequest, "`session` needs one of `name`, `layout` and `host`.")
            }
            switch target {
            case .name(let text), .layout(let text), .host(let text):
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw Failure(.badRequest, "The name of `session` is not empty.")
                }
            }
            return .session(target)
        case "status":
            let states = AgentReport.State.allCases.map(\.rawValue) + ["clear"]
            guard let state = try string("state"), states.contains(state) else {
                throw Failure(.badRequest, "`state` is one of \(states.joined(separator: ", ")).")
            }
            let kind = try string("kind")
            if let kind, AgentReport.Kind(rawValue: kind) == nil {
                throw Failure(.badRequest, "`kind` is one of permission, question and auth.")
            }
            let (target, report) = try statusTarget(params, state: state, kind: kind)
            return .status(target, report: report)
        case "ask":
            guard try string("state") ?? "blocked" == "blocked", try string("kind") ?? "permission" == "permission" else {
                throw Failure(.badRequest, "`ask` is a permission request: `state` blocked and `kind` permission, or neither.")
            }
            let timeout = params["timeout_ms"].map(\.int) ?? defaultAsk
            guard let timeout, (0...longestWait).contains(timeout) else {
                throw Failure(.badRequest, "`timeout_ms` is an integer from 0 to \(longestWait).")
            }
            let (target, report) = try statusTarget(params, state: "blocked", kind: "permission")
            return .ask(
                target, report: report, id: try string("id") ?? "", always: try string("always").flatMap(askRule),
                timeoutMilliseconds: timeout)
        case "secret":
            return .secret(try SecretRequest.parse(params))
        case "forget":
            guard let text = try string("key"), let key = SecretKey(text) else {
                throw Failure(.badRequest, "`key` is gpg:<keyinfo> or askpass:<prompt>.")
            }
            return .forget(key)
        case "color":
            let text = try string("color") ?? ""
            guard text.isEmpty || TabColors.Color(text) != nil else {
                throw Failure(.badRequest, "`color` is #rgb, #rrggbb, a name such as red or bright-blue, or empty.")
            }
            return .color(tab: try tab(), color: TabColors.Color(text))
        default:
            throw Failure(.badRequest, "The methods are \(methods.joined(separator: ", ")).")
        }
    }

    /// The tab or pane of `status` and `ask`, and the report of their keys.
    private static func statusTarget(_ params: JSON, state: String, kind: String?) throws(Failure) -> (StatusTarget, String) {
        func string(_ key: String) throws(Failure) -> String? {
            guard let value = params[key], value != .null else { return nil }
            guard let text = value.string else { throw Failure(.badRequest, "`\(key)` is a string.") }
            return text
        }
        var progress: Int?
        if let value = params["progress"], value != .null {
            guard let percent = value.int, (0...100).contains(percent) else {
                throw Failure(.badRequest, "`progress` is an integer from 0 to 100.")
            }
            progress = percent
        }
        // A name goes in the report as it is, so it holds none of the
        // report's own marks, and no control or format character (BEL,
        // CAN, SUB or a C1 would end the OSC early). The zero-width
        // non-joiner stays, as in `ProgramText.cleaned`: a Persian name needs it.
        for key in ["id", "app"] {
            if let name = try string(key), !isStatusName(name) {
                throw Failure(.badRequest, "`\(key)` holds no `:`, `=`, `;`, line break, control or format character.")
            }
        }
        let report = statusReport(
            state: state, kind: kind, progress: progress, id: try string("id"), app: try string("app"),
            title: try string("title"), message: try string("msg"))
        if let pane = try string("pane") {
            guard pane.hasPrefix("%"), Int(pane.dropFirst()) != nil else {
                throw Failure(.badRequest, "`pane` is a tmux pane such as %3.")
            }
            return (.pane(pane), report)
        }
        guard let tab = params["tab"]?.int else { throw Failure(.badRequest, "`tab` is an integer.") }
        return (.tab(tab), report)
    }

    /// `ask`'s `always` as the notice shows it: cleaned, at most 200
    /// characters; nil when nothing is left.
    static func askRule(_ text: String) -> String? {
        let rule = ProgramText.cleaned(text)
        guard !rule.isEmpty else { return nil }
        return rule.count > 200 ? rule.prefix(199) + "…" : rule
    }

    /// Whether `name` may go in an OSC 7501 report as it is (`status`'s
    /// `id` and `app`).
    static func isStatusName(_ name: String) -> Bool {
        !name.contains { ":=;".contains($0) || $0.isNewline }
            && name.unicodeScalars.allSatisfy {
                switch $0.properties.generalCategory {
                case .control: false
                case .format: $0 == "\u{200C}"
                default: true
                }
            }
    }

    public static let methods = [
        "list", "open", "send", "keys", "screen", "wait", "close", "search", "links", "reload", "zoom", "quick", "output",
        "commands", "palette", "help", "session", "status", "ask", "agents", "reply", "color", "hints",
        "history", "secret", "forget",
    ]

    static var keyNames: String {
        "The names are " + Key.allCases.map(\.rawValue).joined(separator: ", ")
            + ", or a character, after ctrl+, alt+, shift+ or cmd+ (ctrl+c, alt+b, shift+f5)."
    }

    /// One response line's content: a result or an error. It is an `Error`
    /// too, so `parse` can give the response for a line it refuses.
    public struct Response: Error, Sendable, Equatable {
        public var id: JSON
        public var outcome: Result<JSON, Failure>

        public init(id: JSON, result: JSON) {
            self.id = id
            self.outcome = .success(result)
        }

        public init(id: JSON, error: Failure) {
            self.id = id
            self.outcome = .failure(error)
        }

        public var line: String {
            switch outcome {
            case .success(let result):
                JSON.object(["id": id, "result": result]).line
            case .failure(let failure):
                JSON.object([
                    "id": id, "error": ["code": .string(failure.code.rawValue), "message": .string(failure.message)],
                ]).line
            }
        }
    }

    // MARK: Results

    /// A tab as `list` and `open` give it.
    public struct Tab: Sendable, Equatable {
        public var id: Int
        public var title: String
        public var columns: Int
        public var rows: Int
        /// The shell's process id; nil when it could not start.
        public var pid: Int32?
        /// The shell's folder (OSC 7) as `ShellFolder.shown` gives it,
        /// `host:path` on another host; nil before the shell said it.
        public var folder: String?
        /// The host of the shell's folder when it is not this Mac, else nil.
        public var host: String?
        /// The program's progress (OSC 9;4); nil when none shows.
        public var progress: ProgressReport?
        /// The tab rang its bell behind and has not been shown since.
        public var bell = false
        /// The program status records (OSC 7501).
        public var status = AgentStatusWatch()
        /// The tab wants secure keyboard entry: the person turned it on, or
        /// its program asks for a password (`SecureInput.wanted`).
        public var secureInput = false
        /// An ssh tab's connection (`Reconnect.connection`): connected,
        /// lost or reconnecting; nil for every other tab.
        public var connection: String?
        /// The tab's colour (`[tab_colors]`, `color`); nil for none.
        public var color: RGB?
        /// The tab is in a broadcast (Window › Broadcast Input).
        public var broadcast = false

        public init(
            id: Int, title: String, columns: Int, rows: Int, pid: Int32?, folder: String? = nil,
            host: String? = nil, progress: ProgressReport? = nil, bell: Bool = false,
            status: AgentStatusWatch = AgentStatusWatch(),
            secureInput: Bool = false, connection: String? = nil,
            color: RGB? = nil, broadcast: Bool = false
        ) {
            self.id = id
            self.title = title
            self.columns = columns
            self.rows = rows
            self.pid = pid
            self.folder = folder
            self.host = host
            self.progress = progress
            self.bell = bell
            self.status = status
            self.secureInput = secureInput
            self.connection = connection
            self.color = color
            self.broadcast = broadcast
        }

        public var json: JSON {
            [
                "id": .int(id), "title": .string(title), "columns": .int(columns), "rows": .int(rows),
                "pid": pid.map { .int(Int($0)) } ?? .null, "folder": folder.map(JSON.string) ?? .null,
                "host": host.map(JSON.string) ?? .null,
                "progress": progress?.json ?? .null, "bell": .bool(bell), "status": status.json,
                "secure_input": .bool(secureInput), "connection": connection.map(JSON.string) ?? .null,
                "color": color.map { .string($0.hex) } ?? .null, "broadcast": .bool(broadcast),
            ]
        }
    }

    /// What `screen` and `wait` give: the visible lines, right ends
    /// trimmed, the cursor (nil when it is hidden), the title and the size.
    public static func screen(_ screen: Screen, title: String, columns: Int, rows: Int) -> JSON {
        [
            "lines": .array(screen.lines.map(JSON.string)), "title": .string(title),
            "cursor": screen.cursor.map { ["column": .int($0.column), "row": .int($0.row)] } ?? .null,
            "columns": .int(columns), "rows": .int(rows),
        ]
    }

    /// What `search` gives: each match from its first cell to its last, the
    /// newest first, and the rows of history above the screen. A row counts
    /// from the oldest row of the history, so `row - history` is the row
    /// in `screen`'s lines, and a negative one is in the history. Case is
    /// ignored unless the text has an upper-case letter, and the text is
    /// folded as the find bar folds it (`SearchQuery`). `complete` is false
    /// when a regular expression ran out of time: the matches are the
    /// newest ones.
    public static func search(
        _ text: String, matches: [SearchMatch], history: Int, regex: Bool = false, complete: Bool = true
    ) -> JSON {
        func place(_ point: GridPoint) -> JSON { ["row": .int(point.row), "column": .int(point.column)] }
        return [
            "text": .string(text), "regex": .bool(regex), "complete": .bool(complete), "total": .int(matches.count),
            "history": .int(history),
            "matches": .array(matches.map { ["start": place($0.start), "end": place($0.end)] }),
        ]
    }

    /// What `links` gives: each link on the bottom of the screen, as `screen`
    /// reads it, with its target, the text it shows, whether it is an OSC 8
    /// hyperlink, and its cells by row (columns from 0, both ends included).
    public static func links(_ links: [Link]) -> JSON {
        [
            "links": .array(
                links.map { link in
                    [
                        "url": .string(link.url), "text": .string(link.text), "hyperlink": .bool(link.isHyperlink),
                        "spans": .array(
                            link.spans.map {
                                ["row": .int($0.row), "columns": [.int($0.columns.lowerBound), .int($0.columns.upperBound)]]
                            }),
                    ]
                })
        ]
    }

    /// What `hints` gives: each match of the viewport with its label, its
    /// kind (`url`, `file`, `hash`, `ip` or `pattern`), its text, the value
    /// a pick copies, and its cells by row, as `links` gives them; a file
    /// has its `path`, `line` and `column`, a URL its `url`.
    public static func hints(_ hints: [Hint]) -> JSON {
        [
            "hints": .array(
                hints.map { hint in
                    var item: [String: JSON] = [
                        "label": .string(hint.label), "kind": .string(hint.kind.rawValue), "text": .string(hint.text),
                        "value": .string(hint.value),
                        "spans": .array(
                            hint.spans.map {
                                ["row": .int($0.row), "columns": [.int($0.columns.lowerBound), .int($0.columns.upperBound)]]
                            }),
                    ]
                    if let url = hint.url { item["url"] = .string(url) }
                    if let location = hint.location {
                        item["path"] = .string(location.path)
                        if let line = location.line { item["line"] = .int(line) }
                        if let column = location.column { item["column"] = .int(column) }
                    }
                    return .object(item)
                })
        ]
    }

    /// What `palette` gives: whether the palette is open in the tab's
    /// window, and the items its text finds, best first, with the places of
    /// the matched letters in the title (offsets of characters).
    public static func palette(_ rows: [Palette.Row], open: Bool) -> JSON {
        [
            "open": .bool(open),
            "items": .array(
                rows.map { row in
                    [
                        "id": .string(row.item.id), "title": .string(row.item.title), "detail": .string(row.item.detail),
                        "shortcut": .string(row.item.shortcut), "matches": .array(row.titleMatches.map(JSON.int)),
                    ]
                }),
        ]
    }

    // MARK: The socket's place

    /// `$ELABRAVA_SOCKET`, else `$XDG_STATE_HOME/elabrava/control.sock`, else
    /// `~/.local/state/elabrava/control.sock`.
    public static func socketPath(environment: [String: String], home: String = NSHomeDirectory()) -> String {
        if let path = environment["ELABRAVA_SOCKET"], !path.isEmpty { return path }
        let state = environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.local/state"
        return state + "/elabrava/control.sock"
    }
}
