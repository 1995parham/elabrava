import Foundation
import Testing

@testable import ElabravaCore

/// The Claude Code plugin in `integrations/claude-code` (`elabrava-status`):
/// its manifests, its hooks, and its script run with Claude Code's events
/// against a fake `ctl` and, where tmux is installed, a private tmux server.
@Suite struct ClaudeCodePluginTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    static let plugin = root.appending(path: "integrations/claude-code")
    static let script = plugin.appending(path: "scripts/elabrava-status.sh")
    static let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }
    static let jq = ["/opt/homebrew/bin/jq", "/usr/local/bin/jq", "/usr/bin/jq"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    private func json(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: path))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func theMarketplaceListsThePluginByItsOwnName() throws {
        let marketplace = try json(".claude-plugin/marketplace.json")
        let manifest = try json("integrations/claude-code/.claude-plugin/plugin.json")
        #expect(marketplace["name"] as? String == "elabrava")
        let plugins = try #require(marketplace["plugins"] as? [[String: Any]])
        #expect(plugins.map { $0["name"] as? String } == [manifest["name"] as? String])
        #expect(plugins.first?["source"] as? String == "./integrations/claude-code")
        // No version: each commit of the plugin is a new version for its users.
        #expect(manifest["version"] == nil)
    }

    @Test func everyEventRunsTheScriptOnce() throws {
        let hooks = try #require(try json("integrations/claude-code/hooks/hooks.json")["hooks"] as? [String: Any])
        #expect(
            Set(hooks.keys) == [
                "SessionStart", "UserPromptSubmit", "PostToolUse", "PermissionRequest", "Notification", "Stop",
                "StopFailure", "SubagentStart", "SubagentStop", "SessionEnd",
            ])
        for (event, value) in hooks {
            let entries = try #require(value as? [[String: Any]], "\(event)")
            #expect(entries.count == 1, "\(event)")
            #expect(entries.first?["matcher"] as? String == (event == "Notification" ? "elicitation_dialog" : nil))
            let commands = try #require(entries.first?["hooks"] as? [[String: Any]])
            #expect(commands.map { $0["command"] as? String } == ["\"${CLAUDE_PLUGIN_ROOT}\"/scripts/elabrava-status.sh"])
            // A permission request waits up to 25 seconds for a click on Elabrava's notice.
            #expect(commands.map { $0["timeout"] as? Int } == [event == "PermissionRequest" ? 40 : 5], "\(event)")
        }
        #expect(FileManager.default.isExecutableFile(atPath: Self.script.path))
    }

    /// A folder with a fake `ctl` that writes its arguments, one report a
    /// line; `ask` prints `$ELABRAVA_FAKE_ANSWER` and exits with
    /// `$ELABRAVA_FAKE_EXIT`.
    final class Run {
        let folder: URL
        var environment: [String: String]

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-plugin-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder.appending(path: "tmp"), withIntermediateDirectories: true)
            let ctl = folder.appending(path: "ctl")
            try """
            #!/bin/sh
            printf '%s|' "$@" >>'\(folder.path)/ctl.log'
            echo >>'\(folder.path)/ctl.log'
            if [ "$2" = ask ]; then
                [ -n "$ELABRAVA_FAKE_ANSWER" ] && printf '%s\\n' "$ELABRAVA_FAKE_ANSWER"
                exit "${ELABRAVA_FAKE_EXIT:-0}"
            fi

            """
            .write(to: ctl, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ctl.path)
            environment = [
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "ELABRAVA_CTL": ctl.path,
                "TMPDIR": folder.appending(path: "tmp").path,
            ]
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        /// The exit status of the last event.
        var status: Int32 = -1

        /// Runs the script with one event; gives what it printed.
        @discardableResult
        func event(_ fields: [String: Any]) throws -> String {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/bash")
            process.arguments = [ClaudeCodePluginTests.script.path]
            process.environment = environment
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            var event: [String: Any] = ["session_id": "s1", "cwd": "/work/my proj"]
            event.merge(fields) { $1 }
            input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: event))
            try input.fileHandleForWriting.close()
            let printed = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            status = process.terminationStatus
            return String(decoding: printed, as: UTF8.self)
        }

        var reports: [String] {
            let log = (try? String(contentsOf: folder.appending(path: "ctl.log"), encoding: .utf8)) ?? ""
            return log.split(separator: "\n").map(String.init)
        }
    }

    @Test(.enabled(if: jq != nil)) func eachEventGivesItsReport() throws {
        let run = try Run()
        // SessionStart's output would go to Claude's context: the hook prints nothing.
        #expect(try run.event(["hook_event_name": "SessionStart", "source": "startup"]) == "")
        try run.event(["hook_event_name": "SessionStart", "source": "compact"])
        try run.event(["hook_event_name": "UserPromptSubmit"])
        // After a tool, working again only after a blocked state.
        try run.event(["hook_event_name": "PostToolUse"])
        try run.event(["hook_event_name": "PermissionRequest", "tool_name": "Bash"])
        try run.event(["hook_event_name": "PostToolUse"])
        try run.event(["hook_event_name": "Notification", "notification_type": "idle_prompt", "message": "x"])
        try run.event([
            "hook_event_name": "Notification", "notification_type": "elicitation_dialog", "message": "Which one?\nA or B",
        ])
        try run.event(["hook_event_name": "SubagentStart", "agent_type": "Explore", "agent_id": "agent-12345678"])
        try run.event(["hook_event_name": "SubagentStop", "agent_type": "Plan", "agent_id": "no-start"])
        try run.event([
            "hook_event_name": "SubagentStop", "agent_type": "Explore", "agent_id": "agent-12345678",
            "last_assistant_message": "Found it",
        ])
        try run.event(["hook_event_name": "StopFailure", "error": "rate limit"])
        try run.event(["hook_event_name": "Stop"])
        try run.event(["hook_event_name": "UserPromptSubmit"])
        try run.event(["hook_event_name": "SessionEnd"])
        let main = "app=claude-code|title=my proj|"
        #expect(
            run.reports
                == [
                    "status|state=idle|\(main)",
                    "status|state=working|\(main)",
                    "ask|state=blocked|kind=permission|\(main)msg=Allow Bash?|timeout_ms=25000|",
                    "status|state=working|\(main)",
                    "status|state=blocked|kind=question|\(main)msg=Which one? A or B|",
                    "status|state=working|id=sub/Explore-12345678|app=claude-code|title=Explore|",
                    "status|state=done|id=sub/Explore-12345678|app=claude-code|title=Explore|msg=Found it|",
                    "status|state=error|\(main)msg=rate limit|",
                    "status|state=done|\(main)",
                    // A new prompt takes away the finished subagent's record.
                    "status|state=clear|id=sub/Explore-12345678|",
                    "status|state=working|\(main)",
                    "status|state=clear|",
                ].map { "ctl|" + $0 })
    }

    @Test(.enabled(if: jq != nil)) func aPermissionRequestPrintsOnlyAClickedDecision() throws {
        let request: [String: Any] = [
            "hook_event_name": "PermissionRequest", "tool_name": "Bash",
            "tool_input": ["command": "npm test", "description": "Run the tests"],
        ]
        let main = "app=claude-code|title=my proj|"
        let asked = "ctl|ask|state=blocked|kind=permission|\(main)msg=Allow Bash: npm test?|timeout_ms=25000|"
        func ask(_ answer: String?, exit: Int = 0) throws -> (printed: String, reports: [String], status: Int32) {
            let run = try Run()
            if let answer { run.environment["ELABRAVA_FAKE_ANSWER"] = answer }
            run.environment["ELABRAVA_FAKE_EXIT"] = String(exit)
            let printed = try run.event(request)
            return (printed, run.reports, run.status)
        }
        // The documented PermissionRequest output, then working again.
        let allow = try ask(#"{"id":1,"result":{"decision":"allow","tab":null}}"#)
        #expect(
            allow.printed
                == #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"# + "\n")
        #expect(allow.reports == [asked, "ctl|status|state=working|\(main)"])
        #expect(allow.status == 0)
        let deny = try ask(#"{"id":1,"result":{"decision":"deny","tab":null}}"#)
        let denied =
            #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","#
            + #""message":"The person denied this in an Elabrava notification."}}}"#
        #expect(deny.printed == denied + "\n")
        #expect(deny.reports == [asked, "ctl|status|state=working|\(main)"])
        // No decision, an error, a failure or nonsense: nothing, and Claude Code asks.
        let others: [(String?, Int)] = [
            (#"{"id":1,"result":{"decision":"none","tab":null}}"#, 0),
            (#"{"id":1,"error":{"code":"no_such_tab","message":"No tab."}}"#, 1), (nil, 2), ("allow", 0),
            (#"{"id":1,"result":{"decision":"maybe"}}"#, 0),
        ]
        for (answer, exit) in others {
            let none = try ask(answer, exit: exit)
            #expect(none.printed == "", "\(answer ?? "nothing")")
            #expect(none.reports == [asked], "\(answer ?? "nothing")")
            #expect(none.status == 0)
        }
        // With no Elabrava on this machine there is no ctl to ask.
        let run = try Run()
        run.environment["ELABRAVA_CTL"] = run.folder.appending(path: "missing").path
        #expect(try run.event(request) == "")
        #expect(run.reports.isEmpty)
        #expect(run.status == 0)
        // Another tool's detail is its file.
        let edit = try Run()
        try edit.event(["hook_event_name": "PermissionRequest", "tool_name": "Edit", "tool_input": ["file_path": "/w/a.swift"]])
        #expect(edit.reports.first?.contains("msg=Allow Edit: /w/a.swift?|") == true)
    }

    @Test(.enabled(if: jq != nil)) func alwaysAllowKeepsOnlyTheSuggestedAllowRules() throws {
        let allowRule: [String: Any] = [
            "type": "addRules", "behavior": "allow", "destination": "localSettings",
            "rules": [["toolName": "Bash", "ruleContent": "npm test:*"], ["toolName": "Read"]],
        ]
        let suggestions: [[String: Any]] = [
            allowRule, ["type": "setMode", "mode": "acceptEdits", "destination": "session"],
            ["type": "addDirectories", "directories": ["/elsewhere"], "destination": "session"],
            [
                "type": "addRules", "behavior": "deny", "destination": "session",
                "rules": [["toolName": "Bash", "ruleContent": "rm -rf /"]],
            ],
        ]
        let main = "app=claude-code|title=my proj|"
        let asked = "ctl|ask|state=blocked|kind=permission|\(main)msg=Allow Bash: npm test?|"
        func ask(_ suggestions: [[String: Any]]?) throws -> (printed: String, reports: [String]) {
            let run = try Run()
            run.environment["ELABRAVA_FAKE_ANSWER"] = #"{"id":1,"result":{"decision":"always","tab":null}}"#
            var request: [String: Any] = [
                "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "npm test"],
            ]
            if let suggestions { request["permission_suggestions"] = suggestions }
            let printed = try run.event(request)
            #expect(run.status == 0)
            return (printed, run.reports)
        }
        // The notice names the allow rules; the decision keeps the one
        // allow entry, as Claude Code gave it, and nothing else.
        let always = try ask(suggestions)
        #expect(
            always.reports == [
                asked + "always=Bash(npm test:*), Read|timeout_ms=25000|", "ctl|status|state=working|\(main)",
            ])
        let output = try #require(
            JSONSerialization.jsonObject(with: Data(always.printed.utf8)) as? [String: Any])
        let specific = try #require(output["hookSpecificOutput"] as? [String: Any])
        #expect(specific["hookEventName"] as? String == "PermissionRequest")
        let decision = try #require(specific["decision"] as? [String: Any])
        #expect(decision["behavior"] as? String == "allow")
        let kept = try #require(decision["updatedPermissions"] as? [Any])
        #expect(kept.count == 1)
        #expect((kept.first as? NSDictionary) == (allowRule as NSDictionary))
        #expect(always.printed.hasSuffix("}\n") && !always.printed.dropLast().contains("\n"))
        // No allow rule suggested: no Always Allow, and `always` prints nothing.
        for none in [nil, [suggestions[1]], [suggestions[3]]] as [[[String: Any]]?] {
            let plain = try ask(none)
            #expect(plain.printed == "")
            #expect(plain.reports == [asked + "timeout_ms=25000|"])
        }
    }

    @Test(.enabled(if: jq != nil)) func theDoneReportCarriesTheStartOfTheLastAnswer() throws {
        let run = try Run()
        try run.event(["hook_event_name": "Stop", "last_assistant_message": "Done.\nAll tests pass."])
        let long = String(repeating: "ب", count: 300)
        try run.event(["hook_event_name": "Stop", "last_assistant_message": long])
        try run.event(["hook_event_name": "Stop"])
        let main = "ctl|status|state=done|app=claude-code|title=my proj|"
        #expect(run.reports == [main + "msg=Done. All tests pass.|", main + "msg=\(long.prefix(200))|", main])
    }

    @Test(.enabled(if: jq != nil && tmux != nil)) func theMainRecordIsKeptOnThePane() throws {
        let tmux = try #require(Self.tmux)
        let server = "elabrava-plugin-\(UUID().uuidString.prefix(8))"
        func run(_ arguments: [String]) throws -> String {
            let process = Process()
            process.executableURL = URL(filePath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        _ = try run(["new-session", "-d", "-s", "t"])
        defer { _ = try? run(["kill-server"]) }
        let pane = try run(["list-panes", "-F", "#{pane_id}"])
        let socket = try run(["display-message", "-p", "#{socket_path}"])
        let hook = try Run()
        hook.environment["TMUX"] = "\(socket),1,0"
        hook.environment["TMUX_PANE"] = pane
        func options() throws -> [String: String] {
            Dictionary(
                uniqueKeysWithValues: try run(["show-options", "-p", "-t", pane]).split(separator: "\n").map {
                    let parts = $0.split(separator: " ", maxSplits: 1).map(String.init)
                    return (parts[0], parts.count > 1 ? parts[1] : "")
                })
        }

        try hook.event(["hook_event_name": "PermissionRequest", "tool_name": "Bash;"])
        var now = try options()
        #expect(now["@agent_state"] == "blocked")
        #expect(now["@agent_kind"] == "permission")
        #expect(now["@agent_app"] == "claude-code")
        #expect(now["@agent_title"] == "\"my proj\"")
        let since = try #require(now["@agent_since"])
        #expect(now["@agent_msg"]?.contains("Allow Bash;?") == true)
        // A subagent never goes on the pane.
        try hook.event(["hook_event_name": "SubagentStart", "agent_type": "Explore", "agent_id": "a-1"])
        #expect(try options()["@agent_state"] == "blocked")
        try hook.event(["hook_event_name": "Stop"])
        now = try options()
        #expect(now["@agent_state"] == "done")
        #expect(now["@agent_kind"] == nil)
        #expect(now["@agent_msg"] == nil)
        #expect(Int(now["@agent_since"] ?? "") ?? 0 >= Int(since) ?? .max)
        try hook.event(["hook_event_name": "SessionEnd"])
        #expect(try options().keys.filter { $0.hasPrefix("@agent_") }.isEmpty)
    }
}

/// Elabrava › Install Claude Code Plugin…'s commands and answers (`ClaudeCodePlugin`).
@Suite struct ClaudeCodePluginInstallTests {
    @Test func theListSaysWhetherThePluginIsThere() {
        let ours = #"{"id":"elabrava-status@elabrava","scope":"user","enabled":true}"#
        let off = #"{"id":"elabrava-status@elabrava","scope":"user","enabled":false}"#
        let other = #"{"id":"swift-lsp@claude-plugins-official","enabled":true}"#
        #expect(ClaudeCodePlugin.state(fromList: "[\(other),\(ours)]") == .installed(enabled: true))
        #expect(ClaudeCodePlugin.state(fromList: "[\(off)]") == .installed(enabled: false))
        // Another scope's enabled copy counts.
        #expect(ClaudeCodePlugin.state(fromList: "[\(off),\(ours)]") == .installed(enabled: true))
        #expect(ClaudeCodePlugin.state(fromList: "[\(other)]") == .missing)
        #expect(ClaudeCodePlugin.state(fromList: "[]") == .missing)
        #expect(ClaudeCodePlugin.state(fromList: "") == .unknown)
        #expect(ClaudeCodePlugin.state(fromList: "Installed plugins:") == .unknown)
    }

    @Test func theInstallSaysHowItWent() {
        let done =
            #"{"command":"install","outcome":"ok","plugin":"elabrava-status@elabrava","message":"Installed elabrava-status@elabrava"}"#
        #expect(
            ClaudeCodePlugin.outcome(status: 0, output: "Installing…\n\(done)\n", error: "")
                == .init(ok: true, message: "Installed elabrava-status@elabrava"))
        let refused = #"{"command":"install","outcome":"error","message":"Marketplace not found"}"#
        #expect(
            ClaudeCodePlugin.outcome(status: 1, output: refused, error: "")
                == .init(ok: false, message: "Marketplace not found"))
        #expect(
            ClaudeCodePlugin.outcome(status: 127, output: "", error: "zsh:1: command not found: claude\n")
                == .init(ok: false, message: "Claude Code's `claude` is not on the login shell's PATH."))
        #expect(
            ClaudeCodePlugin.outcome(status: 1, output: "", error: "error: unknown option '--marketplace'\n")
                == .init(ok: false, message: "error: unknown option '--marketplace'"))
        #expect(
            ClaudeCodePlugin.outcome(status: 3, output: "", error: "") == .init(ok: false, message: "claude ended with status 3.")
        )
    }

    @Test func claudeRunsInTheLoginShell() throws {
        let bin = FileManager.default.temporaryDirectory.appending(path: "elabrava-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bin) }
        // A login shell that puts the fake claude on PATH, as a profile would.
        let shell = bin.appending(path: "shell")
        try "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nPATH='\(bin.path)':$PATH exec /bin/sh -c \"$2\"\n"
            .write(to: shell, atomically: true, encoding: .utf8)
        let claude = bin.appending(path: "claude")
        try "#!/bin/sh\necho \"$*\"\necho oops >&2\nexit 4\n".write(to: claude, atomically: true, encoding: .utf8)
        for file in [shell, claude] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let answer = try #require(
            ClaudeCodePlugin.run(
                ClaudeCodePlugin.installCommand, environment: ["SHELL": shell.path, "PATH": "/usr/bin:/bin"], timeout: 5))
        #expect(answer.status == 4)
        #expect(answer.output == "plugin install elabrava-status --marketplace 1995parham/elabrava --scope user --json\n")
        #expect(answer.error == "oops\n")
        #expect(ClaudeCodePlugin.shell(environment: [:]) == "/bin/zsh")
        #expect(ClaudeCodePlugin.shell(environment: ["SHELL": "zsh"]) == "/bin/zsh")
    }
}
