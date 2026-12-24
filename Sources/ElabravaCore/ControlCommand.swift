import Foundation

/// `Elabrava ctl <method> [key=value …]`: one request to the running app's
/// control socket. The response goes to stdout as one JSON line; messages
/// go to stderr. Exit 0 on a result, 1 on an error, 2 when no app runs.
public enum ControlCommand {
    public static let usage = """
        usage: Elabrava ctl <method> [key=value ...]
               Elabrava ctl <method> '{"key": value, ...}'

        methods: \(Control.methods.joined(separator: ", "))

        A value is read as JSON when it is JSON (1, true, "a\\r", ["enter"]),
        else as text; text, regex, command and directory are text unless
        quoted. `keys` also takes names with commas (keys=ctrl+c,enter).
        `tab` is $ELABRAVA_TAB when it is not given, so a shell in Elabrava
        can name its own tab; `help` takes `client` instead, the pid of a
        tmux client (#{client_pid}), and opens over the tab that runs it; `status` and `ask` in a tmux pane name $TMUX_PANE
        instead, and the app finds the tab that shows its session. `reply`
        always names its pane: it never takes $TMUX_PANE.

          Elabrava ctl list
          Elabrava ctl open directory=/tmp
          Elabrava ctl open window=true
          Elabrava ctl send tab=1 'text="echo hola\\r"'
          Elabrava ctl keys tab=1 keys=ctrl+c
          Elabrava ctl wait tab=1 text=hola timeout_ms=5000
          Elabrava ctl wait tab=1 status=blocked timeout_ms=60000
          Elabrava ctl screen tab=1
          Elabrava ctl search tab=1 text=error show=true
          Elabrava ctl search tab=1 'text=err(or)?s?' regex=true
          Elabrava ctl reload
          Elabrava ctl zoom tab=1 step=in
          Elabrava ctl quick action=status
          Elabrava ctl commands tab=1
          Elabrava ctl output tab=1 index=0 lines=100
          Elabrava ctl palette tab=1 text=zoom show=true
          Elabrava ctl help tab=1
          Elabrava ctl help client=4242
          Elabrava ctl session name=Main
          Elabrava ctl session layout=avee
          Elabrava ctl session host=death-star.home.1995parham.me
          Elabrava ctl status state=blocked kind=permission app=claude-code msg="Run the tests?"
          Elabrava ctl status state=clear
          Elabrava ctl ask app=claude-code msg="Allow Bash: npm test?" always="Bash(npm test:*)" timeout_ms=25000
          Elabrava ctl agents
          Elabrava ctl reply pane=%3 text=yes
          Elabrava ctl reply pane=%3 host=death-star text="go on"
          Elabrava ctl color tab=1 color=#e5484d
          Elabrava ctl color tab=1 color=
          Elabrava ctl secret description="Password for web1:" timeout_ms=60000
          Elabrava ctl secret kind=confirm description="Deploy to production?"
          Elabrava ctl forget key=gpg:n/0123ABCD
        """

    /// The request line for the arguments after `ctl`, or a message.
    public static func request(_ arguments: [String], environment: [String: String] = [:]) -> Result<String, Usage> {
        guard let method = arguments.first, Control.methods.contains(method) else {
            return .failure(Usage(message: usage))
        }
        var params: [String: JSON] = [:]
        let rest = arguments.dropFirst()
        if rest.count == 1, let only = rest.first, only.hasPrefix("{") {
            guard let object = JSON(line: only)?.object else { return .failure(Usage(message: "Not a JSON object: \(only)")) }
            params = object
        } else {
            for argument in rest {
                guard let equals = argument.firstIndex(of: "="), equals != argument.startIndex else {
                    return .failure(Usage(message: "Not key=value: \(argument)\n\n\(usage)"))
                }
                let key = String(argument[..<equals])
                let text = String(argument[argument.index(after: equals)...])
                var value = JSON(line: text) ?? .string(text)
                // A text key keeps `42` as text; only a quoted string is read.
                if isText(key, of: method), value.string == nil { value = .string(text) }
                if key == "keys", case .string(let names) = value {
                    value = .array(names.split(separator: ",").map { .string(String($0)) })
                }
                params[key] = value
            }
        }
        let tabless: Set = ["list", "open", "reload", "quick", "session", "agents", "reply", "forget"]
        // In a tmux pane `$ELABRAVA_TAB` is the tab that was there when the
        // pane started, which a restart of the app changes: `status` names
        // the pane, and the app finds its tab.
        if method == "status" || method == "ask", params["tab"] == nil, params["pane"] == nil,
            let pane = environment["TMUX_PANE"], !pane.isEmpty
        {
            params["pane"] = .string(pane)
        } else if !tabless.contains(method), params["tab"] == nil, params["pane"] == nil, params["client"] == nil,
            let tab = environment["ELABRAVA_TAB"].flatMap(Int.init)
        {
            params["tab"] = .int(tab)
        }
        return .success(JSON.object(["id": 1, "method": .string(method), "params": .object(params)]).line)
    }

    private static let textKeys: Set = [
        "text", "name", "layout", "command", "directory", "title", "msg", "app", "id", "pane", "color", "host", "always",
        "kind", "tty", "description", "prompt", "error", "repeat", "ok", "cancel", "not_ok", "key",
    ]

    /// Whether `method` takes `key` as text: `regex` is the pattern of
    /// `wait`, and true or false for `search`.
    private static func isText(_ key: String, of method: String) -> Bool {
        textKeys.contains(key) || (key == "regex" && method == "wait")
    }

    public struct Usage: Error, Equatable {
        public var message: String
    }

    /// 0 for a result, 1 for an error response.
    public static func exitCode(response: String) -> Int32 {
        JSON(line: response)?["result"] == nil ? 1 : 0
    }

    /// Runs `ctl` with the arguments after it; the exit code.
    public static func run(_ arguments: [String], environment: [String: String]) -> Int32 {
        let line: String
        switch request(arguments, environment: environment) {
        case .success(let request): line = request
        case .failure(let usage):
            FileHandle.standardError.write(Data((usage.message + "\n").utf8))
            return 1
        }
        let path = Control.socketPath(environment: environment)
        do {
            let response = try ControlClient.call(path: path, line: line)
            print(response)
            return exitCode(response: response)
        } catch {
            switch error {
            case .notRunning:
                FileHandle.standardError.write(Data("Elabrava is not running (no control socket at \(path)).\n".utf8))
                return 2
            case .failed(let message):
                FileHandle.standardError.write(Data((message + "\n").utf8))
                return 1
            }
        }
    }
}
