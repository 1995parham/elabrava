import Foundation

/// `Elabrava mcp`: an MCP server over stdio, JSON-RPC 2.0 with one message
/// per line, in a plain loop with no async runtime. Each tool forwards to
/// the running app's control socket.
///
/// It serves both eras of the protocol. A client of revision 2026-07-28
/// sends the version in each request's `_meta` and may ask
/// `server/discover`; an older client opens with `initialize` and gets
/// 2025-11-25, or the older revision it asks for.
public struct MCPServer {
    public static let modernVersions = ["2026-07-28"]
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let versionKey = "io.modelcontextprotocol/protocolVersion"

    /// Sends one control request line and gives the response line.
    public typealias Call = (String) throws(ControlClient.Failure) -> String

    private let version: String
    private let call: Call
    /// Starts the app and waits for its socket; nil when it listens, else
    /// why not.
    private let launch: () -> String?
    private var nextID = 1

    public init(version: String, call: @escaping Call, launch: @escaping () -> String?) {
        self.version = version
        self.call = call
        self.launch = launch
    }

    /// One line from the client; the lines to write back (none for a
    /// notification).
    public mutating func handle(_ line: String) -> [String] {
        guard let message = JSON(line: line), message.object != nil else {
            return [Self.error(id: .null, code: -32700, message: "Parse error: one JSON-RPC message per line.")]
        }
        guard let id = message["id"], let method = message["method"]?.string else { return [] }
        let params = message["params"] ?? [:]
        if method != "initialize", let requested = params["_meta"]?[Self.versionKey]?.string,
            !Self.modernVersions.contains(requested)
        {
            return [
                Self.error(
                    id: id, code: -32022, message: "Unsupported protocol version",
                    data: ["supported": .array(Self.modernVersions.map(JSON.string)), "requested": .string(requested)])
            ]
        }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            let chosen = Self.legacyVersions.contains(asked) ? asked : Self.legacyVersions[0]
            return [
                Self.result(
                    id: id,
                    [
                        "protocolVersion": .string(chosen), "capabilities": ["tools": [:]], "serverInfo": serverInfo,
                        "instructions": .string(Self.instructions),
                    ])
            ]
        case "server/discover":
            return [
                Self.result(
                    id: id,
                    [
                        "resultType": "complete", "supportedVersions": .array(Self.modernVersions.map(JSON.string)),
                        "capabilities": ["tools": [:]], "instructions": .string(Self.instructions),
                        "_meta": ["io.modelcontextprotocol/serverInfo": serverInfo], "ttlMs": 3_600_000,
                        "cacheScope": "public",
                    ])
            ]
        case "ping":
            return [Self.result(id: id, ["resultType": "complete"])]
        case "tools/list":
            return [
                Self.result(
                    id: id,
                    [
                        "resultType": "complete", "tools": .array(Self.tools.map(\.json)), "ttlMs": 3_600_000,
                        "cacheScope": "public",
                    ])
            ]
        case "tools/call":
            guard let name = params["name"]?.string, let tool = Self.tools.first(where: { $0.name == name }) else {
                return [Self.error(id: id, code: -32602, message: "Unknown tool: \(params["name"]?.line ?? "none")")]
            }
            let arguments = params["arguments"] ?? [:]
            guard arguments.object != nil else {
                return [Self.error(id: id, code: -32602, message: "`arguments` is an object.")]
            }
            return [Self.result(id: id, run(tool, arguments))]
        default:
            return [Self.error(id: id, code: -32601, message: "Method not found: \(method)")]
        }
    }

    private var serverInfo: JSON { ["name": "elabrava", "title": "Elabrava", "version": .string(version)] }

    /// A tool call: the control request, its answer as the tool's result.
    private mutating func run(_ tool: Tool, _ arguments: JSON) -> JSON {
        var arguments = arguments
        // A model reads the whole answer: a long output comes as its last
        // lines unless the call asks for more.
        if tool.method == "output", var object = arguments.object, object["lines"] == nil {
            object["lines"] = .int(Self.outputLines)
            arguments = .object(object)
        }
        let request = JSON.object(["id": .int(nextID), "method": .string(tool.method), "params": arguments]).line
        nextID += 1
        var response: String
        do {
            response = try call(request)
        } catch .notRunning where tool.method == "open" {
            if let problem = launch() { return Self.toolResult(problem, isError: true) }
            do {
                // The new app has a fresh shell already, in a window of its
                // own: a plain open, with `window` or not, gives that tab
                // instead of a second one.
                if arguments.object?.keys.allSatisfy({ $0 == "window" }) ?? false,
                    let first = JSON(line: try call(#"{"id":0,"method":"list"}"#))?["result"]?["tabs"]?.array?.first
                {
                    response = JSON.object(["id": 0, "result": ["tab": first]]).line
                } else {
                    response = try call(request)
                }
            } catch {
                return Self.toolResult(Self.describe(error), isError: true)
            }
        } catch {
            return Self.toolResult(Self.describe(error), isError: true)
        }
        guard let answer = JSON(line: response) else {
            return Self.toolResult("Elabrava answered with something that is not JSON.", isError: true)
        }
        if let error = answer["error"] {
            let code = error["code"]?.string ?? "error"
            return Self.toolResult("\(code): \(error["message"]?.string ?? "")", isError: true)
        }
        let result = answer["result"] ?? [:]
        if tool.method == "output" { return Self.textResult(result, key: "output") }
        if tool.method == "history", result["text"] != nil { return Self.textResult(result, key: "text") }
        guard tool.method == "screen" || tool.method == "wait" else { return Self.toolResult(result.line, isError: false) }
        // The screen as text a model reads directly, then the rest as JSON.
        var lines = result["lines"]?.array?.compactMap(\.string) ?? []
        while lines.last?.isEmpty == true { lines.removeLast() }
        var rest = result.object ?? [:]
        rest["lines"] = nil
        return [
            "resultType": "complete", "isError": false,
            "content": [
                ["type": "text", "text": .string(lines.joined(separator: "\n"))],
                ["type": "text", "text": .string(JSON.object(rest).line)],
            ],
        ]
    }

    /// A command's output or a history as text a model reads directly,
    /// then the rest (the command, its exit status, its time, its folder;
    /// the format and the bytes) as JSON.
    private static func textResult(_ result: JSON, key: String) -> JSON {
        var rest = result.object ?? [:]
        rest[key] = nil
        return [
            "resultType": "complete", "isError": false,
            "content": [
                ["type": "text", "text": .string(result[key]?.string ?? "")],
                ["type": "text", "text": .string(JSON.object(rest).line)],
            ],
        ]
    }

    private static func describe(_ error: ControlClient.Failure) -> String {
        switch error {
        case .notRunning: "Elabrava is not running. Call elabrava_open to start it."
        case .failed(let message): message
        }
    }

    private static func toolResult(_ text: String, isError: Bool) -> JSON {
        ["resultType": "complete", "isError": .bool(isError), "content": [["type": "text", "text": .string(text)]]]
    }

    private static func result(id: JSON, _ result: JSON) -> String {
        JSON.object(["jsonrpc": "2.0", "id": id, "result": result]).line
    }

    private static func error(id: JSON, code: Int, message: String, data: JSON? = nil) -> String {
        var error: [String: JSON] = ["code": .int(code), "message": .string(message)]
        error["data"] = data
        return JSON.object(["jsonrpc": "2.0", "id": id, "error": .object(error)]).line
    }

    static let instructions = """
        Elabrava is a terminal. Open a tab with elabrava_open (it starts the app when it is not running), \
        type with elabrava_send (\\r is Return) and elabrava_keys, read the screen with elabrava_screen, \
        and wait for output with elabrava_wait instead of sleeping. With the shell integration, \
        elabrava_output gives a finished command's output (its last \(outputLines) lines unless you ask for more) and exit status, also after it scrolled off \
        the screen, and elabrava_commands lists the recent ones. elabrava_history gives the whole history of a tab, \
        or writes it to a file. elabrava_agents lists what every program that reports \
        its status (other coding agents too) says, in every tab and tmux pane. A tab is a real shell of the user.
        """

    // MARK: The tools

    struct Tool {
        let name: String
        let method: String
        let description: String
        let properties: [String: JSON]
        let required: [String]

        var json: JSON {
            [
                "name": .string(name), "description": .string(description),
                "inputSchema": [
                    "type": "object", "properties": .object(properties),
                    "required": .array(required.map(JSON.string)), "additionalProperties": false,
                ],
            ]
        }
    }

    /// The lines of a command's output that `elabrava_output` gives when
    /// the call does not say.
    static let outputLines = 2000

    private static let tab: JSON = ["type": "integer", "description": "The tab's id, from elabrava_list or elabrava_open."]

    static let tools = [
        Tool(
            name: "elabrava_open", method: "open",
            description:
                "Open a new terminal tab in the window in front, or in a new window with window: true, and give its id. Starts Elabrava when it is not running.",
            properties: [
                "command": [
                    "type": "string", "description": "A command for the shell to run (-c) instead of an interactive shell.",
                ],
                "directory": ["type": "string", "description": "The absolute path of the folder to start in; home by default."],
                "window": [
                    "type": "boolean",
                    "description": "Open the tab in a new window, behind the window in front, instead of as a tab of it.",
                ],
            ], required: []),
        Tool(
            name: "elabrava_send", method: "send",
            description: "Type text into a tab, byte for byte. Use \\r for Return: \"ls -la\\r\".",
            properties: ["tab": tab, "text": ["type": "string", "description": "The text to type."]],
            required: ["tab", "text"]),
        Tool(
            name: "elabrava_keys", method: "keys",
            description:
                "Press named keys in a tab, in order: \(Key.allCases.map(\.rawValue).joined(separator: ", ")), or one character, each after any of ctrl+, alt+, shift+ and cmd+ (ctrl+c, ctrl+d, alt+b, shift+f5). A key sends what the keyboard sends in that program, such as ESC O A for up in vim.",
            properties: [
                "tab": tab,
                "keys": [
                    "type": "array", "items": ["type": "string"], "minItems": 1,
                    "description": "Key names, such as [\"ctrl+c\"].",
                ],
            ], required: ["tab", "keys"]),
        Tool(
            name: "elabrava_screen", method: "screen",
            description: "Read a tab's screen: the visible lines as text, then the cursor, the title and the size as JSON.",
            properties: ["tab": tab], required: ["tab"]),
        Tool(
            name: "elabrava_wait", method: "wait",
            description:
                "Wait until a tab's screen shows a text or matches a regex (lines joined with newlines; ^ and $ match at each line), or until the tab's program status (see elabrava_list) is a state, then read the screen. Fails with timeout when it does not. The screen also shows the command you typed, so wait for text that only the output has (after `echo hola-$((6*7))`, wait for `hola-42`).",
            properties: [
                "tab": tab, "text": ["type": "string", "description": "Text to wait for."],
                "regex": ["type": "string", "description": "A regular expression to wait for, instead of text."],
                "status": [
                    "type": "string", "enum": ["idle", "working", "done", "blocked", "error", "none"],
                    "description": "A program status to wait for, instead of text; none is no status.",
                ],
                "timeout_ms": [
                    "type": "integer", "minimum": 0, "maximum": .int(Control.longestWait),
                    "description": "How long to wait, in milliseconds; 10000 by default.",
                ],
            ], required: ["tab"]),
        Tool(
            name: "elabrava_list", method: "list",
            description:
                "List the open tabs: id, title, columns, rows, the pid of the shell, its folder (null until the shell reports one; `host:path` with `host` set when the shell is on another machine, such as a server over ssh), the progress a program reports (OSC 9;4: state and percent, or null), whether the tab rang its bell behind, and `status`, what a program such as a coding agent says it is doing (OSC 7501), or null: its most urgent record's state (idle, working, done, blocked, error), kind when blocked (permission, question, auth), percent, app, title and message, and every record in `records`. Also `notifications`: whether macOS lets Elabrava's notifications through (allowed, denied, not_determined or unavailable).",
            properties: [:], required: []),
        Tool(
            name: "elabrava_search", method: "search",
            description:
                "Find a text, or a regular expression, in a tab's history and screen. Gives each match's first and last cell as row and column, the newest first, and `history`, the rows above the screen: `row - history` is the line of elabrava_screen, negative in the history. Case is ignored unless the text has an upper-case letter. The text is folded: diacritics and the Arabic harakat are ignored, the zero-width joiners are left out, and the Arabic ي and ك match the Persian ی and ک. A match never goes past the end of a line. `complete` is false when a regular expression ran out of time (50 ms): the matches are then the newest ones.",
            properties: [
                "tab": tab, "text": ["type": "string", "description": "The text to find."],
                "regex": [
                    "type": "boolean",
                    "description":
                        "The text is a regular expression (ICU syntax, at most 1000 characters; ^ and $ match at each line). False by default.",
                ],
                "show": [
                    "type": "boolean",
                    "description":
                        "Also open the tab's find bar with the text, so the person sees the matches. False by default.",
                ],
            ], required: ["tab", "text"]),
        Tool(
            name: "elabrava_close", method: "close", description: "Close a tab; its shell gets SIGHUP.",
            properties: ["tab": tab], required: ["tab"]),
        Tool(
            name: "elabrava_links", method: "links",
            description:
                "List the links on a tab's screen: OSC 8 hyperlinks and http, https, mailto and file URLs in the text. Each has its url, its text and its cells by row (columns from 0, both ends included).",
            properties: ["tab": tab], required: ["tab"]),
        Tool(
            name: "elabrava_output", method: "output",
            description:
                "Read the output of a command that finished in a tab, as text in the order it was written, then its command line, exit status (null when the shell did not send one), seconds and folder as JSON. Needs the shell integration (zsh in Elabrava). `complete` is false when the history dropped its first lines; `output` is null when it dropped them all. Fails with alternate_screen while a full-screen program (less, vim) runs in the tab.",
            properties: [
                "tab": tab,
                "index": [
                    "type": "integer", "minimum": 0,
                    "description": "Which command: 0 is the last one that finished, 1 the one before; 0 by default.",
                ],
                "lines": [
                    "type": "integer", "minimum": 1,
                    "description":
                        .string(
                            "Give only the last this many lines of the output; \(outputLines) by default. `skipped` says how many lines were left out before them."
                        ),
                ],
            ], required: ["tab"]),
        Tool(
            name: "elabrava_history", method: "history",
            description:
                "Read a tab's whole history and screen: lines that only wrapped joined, as the program wrote them, Persian in logical order. As plain text (the default), html (a page with the colours and styles) or vt (the text with its SGR colour sequences). With `path`, writes it to that file instead (readable by the user only) and gives the path and the bytes. An answer holds at most \(Export.maxAnswerBytes) bytes; a longer history fails with too_large, so give `path`.",
            properties: [
                "tab": tab,
                "format": ["type": "string", "enum": ["plain", "html", "vt"], "description": "plain by default."],
                "path": [
                    "type": "string",
                    "description": "An absolute file path to write the history to; an existing file is replaced whole.",
                ],
            ], required: ["tab"]),
        Tool(
            name: "elabrava_commands", method: "commands",
            description:
                "List the commands that finished in a tab, the last first, each with its index for elabrava_output, command line, exit status, seconds and folder, and the command that runs now (null at a prompt).",
            properties: ["tab": tab], required: ["tab"]),
        Tool(
            name: "elabrava_zoom", method: "zoom",
            description:
                "Change a tab's font size by one step, as Command-plus, Command-minus and Command-0 do; gives the new size.",
            properties: [
                "tab": tab,
                "step": [
                    "type": "string", "enum": .array(FontZoom.Step.allCases.map { .string($0.rawValue) }),
                    "description": "\"in\" is larger, \"out\" smaller, \"reset\" the size of the config file.",
                ],
            ], required: ["tab", "step"]),
        Tool(
            name: "elabrava_reload", method: "reload",
            description:
                "Read Elabrava's config file again and apply it to every window. Gives `changed`; fails with bad_config, and keeps the settings, when the file has a problem.",
            properties: [:], required: []),
        Tool(
            name: "elabrava_quick", method: "quick",
            description:
                "The quick terminal that the global hotkey shows: show, hide or toggle it, or only tell its state (status, the default), with whether its hotkey is registered.",
            properties: [
                "action": [
                    "type": "string", "enum": .array(QuickTerminal.Action.allCases.map { .string($0.rawValue) }),
                    "description": "What to do; status by default.",
                ]
            ], required: []),
        Tool(
            name: "elabrava_session", method: "session",
            description:
                "With [tmux] tabs on: show the tab of a tmux session (name), of a tmuxp layout's session (layout, the file's name without .yaml) or of an ssh host (host), and open one when there is none. Give exactly one. Gives the tab and `opened`.",
            properties: [
                "name": ["type": "string", "description": "A session of tmux's default server; made when it does not run."],
                "layout": ["type": "string", "description": "A tmuxp layout; loaded when its session does not run."],
                "host": ["type": "string", "description": "A host of ssh's config; ssh, then tmux on the host."],
            ], required: []),
        Tool(
            name: "elabrava_agents", method: "agents",
            description:
                "List what every program that reports its status (OSC 7501 or elabrava's `status`, such as other coding agents) says, across all tabs and tmux panes: blocked first, then error, working, done and idle, the latest change first. Each has its tab, tab_title, pane (a tmux pane such as %3, or null), window (\"session: index name\" of that pane, or null), place, state, kind, percent, id, app, title, message and seconds since it took its state.",
            properties: [:], required: []),
        Tool(
            name: "elabrava_color", method: "color",
            description:
                "Colour a tab, over the rules of the config's [tab_colors]: a strip under the tab bar and a coloured square before its title. An empty color gives the tab back to the rules. Gives the tab, with its `color`.",
            properties: [
                "tab": tab,
                "color": [
                    "type": "string",
                    "description":
                        "#rgb, #rrggbb, or a colour of the theme (black, red, green, yellow, blue, magenta, cyan, white, bright-red and so on); empty to clear.",
                ],
            ], required: ["tab", "color"]),
    ]

    // MARK: The process

    /// Runs the server on stdin and stdout until stdin ends.
    public static func run(environment: [String: String]) -> Int32 {
        let path = Control.socketPath(environment: environment)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        var server = MCPServer(
            version: version,
            call: { line throws(ControlClient.Failure) in try ControlClient.call(path: path, line: line) },
            launch: { startApp(socket: path, environment: environment) })
        while let line = readLine(strippingNewline: true) {
            for answer in server.handle(line) {
                print(answer)
                fflush(stdout)
            }
        }
        return 0
    }

    /// Starts the app bundle this binary is in with `open -n`, and waits up
    /// to ten seconds for its socket. An app started so does not inherit
    /// this process's environment, so the variables that place the socket
    /// and the config are passed on.
    static func startApp(socket path: String, environment: [String: String]) -> String? {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else {
            return "Elabrava is not running, and this binary is not inside Elabrava.app to start it."
        }
        var arguments = ["-n", bundle.path, "--env", "ELABRAVA_SOCKET=\(path)"]
        for key in ["XDG_CONFIG_HOME", "XDG_STATE_HOME"] {
            if let value = environment[key], !value.isEmpty { arguments += ["--env", "\(key)=\(value)"] }
        }
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = arguments
        open.standardOutput = FileHandle.standardError
        do {
            try open.run()
            open.waitUntilExit()
        } catch {
            return "Could not start \(bundle.path): \(error.localizedDescription)"
        }
        guard open.terminationStatus == 0 else { return "`open` could not start \(bundle.path)." }
        let deadline = Date.now + 10
        while Date.now < deadline {
            if let fd = try? ControlClient.connect(path) {
                close(fd)
                return nil
            }
            usleep(100_000)
        }
        return "Elabrava started, but its socket \(path) did not appear in 10 seconds."
    }
}
