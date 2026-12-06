import Foundation
import Testing

/// The status hooks for other coding agents in `integrations/` (Codex,
/// Gemini CLI, GitHub Copilot CLI, Grok Build, and the Amp plugin's script)
/// and their shared reporter `integrations/lib/elabrava-report.sh`: the
/// sample configs, and each script run with its agent's events against a
/// fake `ctl` and, where tmux is installed, a private tmux server.
@Suite struct AgentIntegrationsTests {
    static let integrations = ClaudeCodePluginTests.root.appending(path: "integrations")
    static let jq = ClaudeCodePluginTests.jq
    static let tmux = ClaudeCodePluginTests.tmux

    static func script(_ agent: String) -> URL {
        integrations.appending(path: "\(agent)/elabrava-status.sh")
    }

    private func json(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.integrations.appending(path: path))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// A folder with a fake `ctl` that writes its arguments, one report a line.
    final class Run {
        let folder: URL
        let script: URL
        var environment: [String: String]

        init(_ agent: String) throws {
            script = AgentIntegrationsTests.script(agent)
            folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-agent-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder.appending(path: "tmp"), withIntermediateDirectories: true)
            let ctl = folder.appending(path: "ctl")
            try "#!/bin/sh\nprintf '%s|' \"$@\" >>'\(folder.path)/ctl.log'\necho >>'\(folder.path)/ctl.log'\n"
                .write(to: ctl, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ctl.path)
            environment = [
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "ELABRAVA_CTL": ctl.path,
                "TMPDIR": folder.appending(path: "tmp").path,
            ]
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        /// Runs the script with the event on stdin and the arguments; gives what it printed.
        @discardableResult
        func event(_ fields: [String: Any], arguments: [String] = []) throws -> String {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/bash")
            process.arguments = [script.path] + arguments
            process.environment = environment
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            if !fields.isEmpty {
                input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: fields))
            }
            try input.fileHandleForWriting.close()
            let printed = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: printed, as: UTF8.self)
        }

        var reports: [String] {
            let log = (try? String(contentsOf: folder.appending(path: "ctl.log"), encoding: .utf8)) ?? ""
            return log.split(separator: "\n").map(String.init)
        }
    }

    // MARK: Codex

    @Test func codexHooksRunTheScriptForEachEventItMaps() throws {
        let hooks = try #require(try json("codex/hooks.json")["hooks"] as? [String: Any])
        #expect(
            Set(hooks.keys) == [
                "SessionStart", "UserPromptSubmit", "PostToolUse", "PermissionRequest", "Stop", "PostModelRequest",
                "Interrupt", "SessionEnd",
            ])
        for (event, value) in hooks {
            let entries = try #require(value as? [[String: Any]], "\(event)")
            #expect(entries.count == 1, "\(event)")
            let commands = try #require(entries.first?["hooks"] as? [[String: Any]])
            #expect(
                commands.map { $0["command"] as? String } == [
                    "$HOME/.local/share/elabrava/integrations/codex/elabrava-status.sh"
                ])
            // SessionEnd and Interrupt take at most 3 seconds.
            #expect(commands.map { $0["timeout"] as? Int } == [["SessionEnd", "Interrupt"].contains(event) ? 3 : 5])
        }
        #expect(FileManager.default.isExecutableFile(atPath: Self.script("codex").path))
    }

    @Test(.enabled(if: jq != nil)) func codexEventsGiveTheirReports() throws {
        let run = try Run("codex")
        func event(_ fields: [String: Any]) throws {
            var event: [String: Any] = ["session_id": "s1", "cwd": "/work/my proj", "model": "m"]
            event.merge(fields) { $1 }
            // SessionStart's and UserPromptSubmit's output would go to the model's context.
            #expect(try run.event(event) == "")
        }
        try event(["hook_event_name": "SessionStart", "source": "startup"])
        try event(["hook_event_name": "SessionStart", "source": "compact"])
        try event(["hook_event_name": "UserPromptSubmit", "prompt": "hi"])
        // After a tool, working again only after a blocked state.
        try event(["hook_event_name": "PostToolUse", "tool_name": "Bash"])
        try event(["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm"]])
        try event(["hook_event_name": "PostToolUse", "tool_name": "Bash"])
        try event([
            "hook_event_name": "PermissionRequest", "tool_name": "Bash",
            "tool_input": ["command": "rm", "description": "Delete\nthe build"],
        ])
        try event(["hook_event_name": "Interrupt"])
        try event(["hook_event_name": "PostModelRequest", "status": "completed"])
        try event(["hook_event_name": "PostModelRequest", "status": "failed", "error": "x", "agent_id": "a1"])
        try event(["hook_event_name": "PostModelRequest", "status": "failed", "error": "rate limit"])
        try event(["hook_event_name": "PostModelRequest", "status": "failed", "error": ["message": "overloaded"]])
        try event(["hook_event_name": "Stop", "stop_hook_active": false])
        try event(["hook_event_name": "PreToolUse", "tool_name": "Bash"])
        try event(["hook_event_name": "SessionEnd", "reason": "other"])
        let main = "app=codex|title=my proj|"
        #expect(
            run.reports
                == [
                    "status|state=idle|\(main)",
                    "status|state=working|\(main)",
                    "status|state=blocked|kind=permission|\(main)msg=Allow Bash?|",
                    "status|state=working|\(main)",
                    "status|state=blocked|kind=permission|\(main)msg=Delete the build|",
                    "status|state=idle|\(main)",
                    "status|state=error|\(main)msg=rate limit|",
                    "status|state=error|\(main)msg=overloaded|",
                    "status|state=done|\(main)",
                    "status|state=clear|",
                ].map { "ctl|" + $0 })
    }

    @Test(.enabled(if: jq != nil)) func codexNotifyReportsTheTurnAsDone() throws {
        let run = try Run("codex")
        let turn: [String: Any] = [
            "type": "agent-turn-complete", "thread-id": "t1", "turn-id": "u1", "cwd": "/work/repo",
            "input-messages": ["hi"], "last-assistant-message": "Done.",
        ]
        let argument = String(decoding: try JSONSerialization.data(withJSONObject: turn), as: UTF8.self)
        #expect(try run.event([:], arguments: [argument]) == "")
        try run.event([:], arguments: [#"{"type":"something-else","cwd":"/work/repo"}"#])
        #expect(run.reports == ["ctl|status|state=done|app=codex|title=repo|"])
    }

    // MARK: Gemini CLI

    @Test func geminiSettingsRunTheScriptForEachEventItMaps() throws {
        let hooks = try #require(try json("gemini-cli/settings.json")["hooks"] as? [String: Any])
        #expect(
            Set(hooks.keys) == ["SessionStart", "BeforeAgent", "AfterTool", "Notification", "AfterAgent", "SessionEnd"])
        for (event, value) in hooks {
            let entries = try #require(value as? [[String: Any]], "\(event)")
            #expect(entries.count == 1, "\(event)")
            let commands = try #require(entries.first?["hooks"] as? [[String: Any]])
            #expect(
                commands.map { $0["command"] as? String } == [
                    "$HOME/.local/share/elabrava/integrations/gemini-cli/elabrava-status.sh"
                ])
            // milliseconds
            #expect(commands.map { $0["timeout"] as? Int } == [5000])
            #expect(commands.map { $0["type"] as? String } == ["command"])
        }
        #expect(FileManager.default.isExecutableFile(atPath: Self.script("gemini-cli").path))
    }

    @Test(.enabled(if: jq != nil)) func geminiEventsGiveTheirReports() throws {
        let run = try Run("gemini-cli")
        func event(_ fields: [String: Any]) throws {
            var event: [String: Any] = [
                "session_id": "s1", "cwd": "/work/my proj", "transcript_path": "/t", "timestamp": "2026-12-06T10:00:00Z",
            ]
            event.merge(fields) { $1 }
            // Gemini CLI parses stdout as JSON: only the empty object.
            #expect(try run.event(event) == "{}\n")
        }
        try event(["hook_event_name": "SessionStart", "source": "startup"])
        try event(["hook_event_name": "BeforeAgent", "prompt": "hi"])
        try event(["hook_event_name": "AfterTool", "tool_name": "read_file"])
        try event([
            "hook_event_name": "Notification", "notification_type": "ToolPermission",
            "message": "Allow\twrite_file?", "details": ["tool_name": "write_file"],
        ])
        try event(["hook_event_name": "AfterTool", "tool_name": "write_file"])
        try event(["hook_event_name": "Notification", "notification_type": "Other", "message": "x"])
        try event(["hook_event_name": "BeforeTool", "tool_name": "read_file"])
        try event(["hook_event_name": "AfterAgent", "prompt": "hi", "prompt_response": "ok", "stop_hook_active": false])
        try event(["hook_event_name": "SessionEnd", "reason": "exit"])
        let main = "app=gemini-cli|title=my proj|"
        #expect(
            run.reports
                == [
                    "status|state=idle|\(main)",
                    "status|state=working|\(main)",
                    "status|state=blocked|kind=permission|\(main)msg=Allow write_file?|",
                    "status|state=working|\(main)",
                    "status|state=done|\(main)",
                    "status|state=clear|",
                ].map { "ctl|" + $0 })
    }

    // MARK: GitHub Copilot CLI

    @Test func copilotHooksRunTheScriptForEachEventItMaps() throws {
        let file = try json("copilot-cli/elabrava.json")
        #expect(file["version"] as? Int == 1)
        let hooks = try #require(file["hooks"] as? [String: Any])
        #expect(
            Set(hooks.keys) == [
                "sessionStart", "userPromptSubmitted", "postToolUse", "notification", "agentStop", "errorOccurred",
                "sessionEnd",
            ])
        for (event, value) in hooks {
            let entries = try #require(value as? [[String: Any]], "\(event)")
            #expect(entries.count == 1, "\(event)")
            let entry = try #require(entries.first)
            // The camelCase input names no event: the command gives it.
            #expect(
                entry["bash"] as? String == "$HOME/.local/share/elabrava/integrations/copilot-cli/elabrava-status.sh \(event)"
            )
            #expect(entry["type"] as? String == "command")
            #expect(entry["timeoutSec"] as? Int == 5)
            #expect(
                entry["matcher"] as? String == (event == "notification" ? "permission_prompt|elicitation_dialog" : nil))
        }
        #expect(FileManager.default.isExecutableFile(atPath: Self.script("copilot-cli").path))
    }

    @Test(.enabled(if: jq != nil)) func copilotEventsGiveTheirReports() throws {
        let run = try Run("copilot-cli")
        func event(_ name: String, _ fields: [String: Any] = [:]) throws {
            var event: [String: Any] = ["sessionId": "s1", "cwd": "/work/my proj", "timestamp": 1_704_614_400_000]
            event.merge(fields) { $1 }
            #expect(try run.event(event, arguments: [name]) == "")
        }
        try event("sessionStart", ["source": "new"])
        try event("userPromptSubmitted", ["prompt": "hi"])
        try event("postToolUse", ["toolName": "bash"])
        try event("notification", ["notification_type": "permission_prompt", "message": "Run rm?"])
        try event("postToolUse", ["toolName": "bash"])
        try event("notification", ["notification_type": "elicitation_dialog", "message": "Which one?\nA or B"])
        try event("notification", ["notification_type": "agent_idle", "message": "x"])
        try event("errorOccurred", ["error": ["message": "retrying"], "recoverable": true])
        try event("errorOccurred", ["error": ["message": "quota exceeded", "name": "Error"], "recoverable": false])
        try event("agentStop", ["stopReason": "end_turn"])
        try event("preToolUse", ["toolName": "bash"])
        try event("sessionEnd", ["reason": "user_exit"])
        let main = "app=copilot-cli|title=my proj|"
        #expect(
            run.reports
                == [
                    "status|state=idle|\(main)",
                    "status|state=working|\(main)",
                    "status|state=blocked|kind=permission|\(main)msg=Run rm?|",
                    "status|state=working|\(main)",
                    "status|state=blocked|kind=question|\(main)msg=Which one? A or B|",
                    "status|state=error|\(main)msg=quota exceeded|",
                    "status|state=done|\(main)",
                    "status|state=clear|",
                ].map { "ctl|" + $0 })
    }

    // MARK: Grok Build

    @Test func grokHooksRunTheScriptForEachEventItMaps() throws {
        let hooks = try #require(try json("grok-build/hooks.json")["hooks"] as? [String: Any])
        // Notification carries no documented fields, so nothing reports blocked.
        #expect(Set(hooks.keys) == ["SessionStart", "UserPromptSubmit", "Stop", "StopFailure", "SessionEnd"])
        for (event, value) in hooks {
            let entries = try #require(value as? [[String: Any]], "\(event)")
            #expect(entries.count == 1, "\(event)")
            #expect(entries.first?["matcher"] == nil, "\(event)")
            let commands = try #require(entries.first?["hooks"] as? [[String: Any]])
            #expect(
                commands.map { $0["command"] as? String } == [
                    "$HOME/.local/share/elabrava/integrations/grok-build/elabrava-status.sh"
                ])
            #expect(commands.map { $0["type"] as? String } == ["command"])
            // seconds; SessionEnd's own default is 1.5
            #expect(commands.map { $0["timeout"] as? Int } == [event == "SessionEnd" ? 3 : 5])
        }
        #expect(FileManager.default.isExecutableFile(atPath: Self.script("grok-build").path))
    }

    @Test(.enabled(if: jq != nil)) func grokEventsGiveTheirReports() throws {
        let run = try Run("grok-build")
        func event(_ name: String, _ fields: [String: Any] = [:]) throws {
            var event: [String: Any] = [
                "hookEventName": name, "sessionId": "s1", "cwd": "/work/my proj", "workspaceRoot": "/work",
            ]
            event.merge(fields) { $1 }
            // UserPromptSubmit's output would be read as a decision.
            #expect(try run.event(event) == "")
        }
        try event("SessionStart")
        try event("UserPromptSubmit")
        try event("PreToolUse", ["toolName": "bash", "toolInput": ["command": "ls"]])
        try event("PostToolUse", ["toolName": "bash", "toolInput": ["command": "ls"]])
        try event("Notification")
        try event("PermissionDenied", ["toolName": "bash"])
        try event("Stop")
        try event("UserPromptSubmit")
        try event("StopFailure")
        try event("SessionEnd")
        // GROK_HOOK_EVENT names the event when the input does not.
        run.environment["GROK_HOOK_EVENT"] = "Stop"
        #expect(try run.event(["sessionId": "s1", "cwd": "/work/repo"]) == "")
        let main = "app=grok-build|title=my proj|"
        #expect(
            run.reports
                == [
                    "status|state=idle|\(main)",
                    "status|state=working|\(main)",
                    "status|state=done|\(main)",
                    "status|state=working|\(main)",
                    "status|state=error|\(main)",
                    "status|state=clear|",
                    "status|state=done|app=grok-build|title=repo|",
                ].map { "ctl|" + $0 })
    }

    // MARK: Amp

    @Test func ampPluginListensOnlyToTheEventsItMaps() throws {
        let plugin = try String(
            contentsOf: Self.integrations.appending(path: "amp/elabrava.ts"), encoding: .utf8)
        let events = try Regex(#"amp\.on\('([a-z.]+)'"#)
        #expect(
            Set(plugin.matches(of: events).map { String($0.output[1].substring ?? "") }) == [
                "session.start", "agent.start", "agent.end",
            ])
        // tool.call must return a decision: the plugin never takes one, so no tool waits on it.
        #expect(!plugin.contains("on('tool.call'"))
        #expect(plugin.contains("export default function (amp: PluginAPI)"))
        #expect(plugin.contains("amp.onDispose("))
        // The report goes as arguments, never through Amp's shell template.
        #expect(plugin.contains("Bun.spawn([script, state, thread, folder]"))
        #expect(!plugin.contains(".$`"))
        #expect(plugin.contains("/.local/share/elabrava/integrations/amp/elabrava-status.sh"))
        #expect(FileManager.default.isExecutableFile(atPath: Self.script("amp").path))
    }

    @Test(.enabled(if: jq != nil)) func ampScriptReportsTheStateItIsGiven() throws {
        let run = try Run("amp")
        for state in ["idle", "working", "blocked", "done", "error", "sleeping", "clear"] {
            #expect(try run.event([:], arguments: [state, "T-1", "/work/my proj"]) == "")
        }
        // No folder, no title; a folder's control characters become spaces.
        try run.event([:], arguments: ["done", "T-1"])
        try run.event([:], arguments: ["done", "T-1", "/work/a\u{1B}[31mb"])
        try run.event([:])
        let main = "app=amp|title=my proj|"
        #expect(
            run.reports
                == [
                    "status|state=idle|\(main)",
                    "status|state=working|\(main)",
                    "status|state=done|\(main)",
                    "status|state=error|\(main)",
                    "status|state=clear|",
                    "status|state=done|app=amp|",
                    "status|state=done|app=amp|title=a [31mb|",
                ].map { "ctl|" + $0 })
    }

    // MARK: The shared reporter

    @Test(.enabled(if: jq != nil)) func eachAgentKeepsItsOwnBlockedState() throws {
        let codex = try Run("codex")
        let gemini = try Run("gemini-cli")
        gemini.environment["TMPDIR"] = codex.environment["TMPDIR"]
        try codex.event([
            "hook_event_name": "PermissionRequest", "session_id": "same", "cwd": "/w", "tool_name": "Bash",
        ])
        // Gemini's session of the same id was never blocked: no working after a tool.
        try gemini.event(["hook_event_name": "AfterTool", "session_id": "same", "cwd": "/w"])
        #expect(gemini.reports.isEmpty)
        // A session id that is not a file name stays inside the state folder.
        try codex.event([
            "hook_event_name": "PermissionRequest", "session_id": "../../x", "cwd": "/w", "tool_name": "Bash",
        ])
        let states = codex.folder.appending(path: "tmp/codex-elabrava")
        #expect(
            Set(try FileManager.default.contentsOfDirectory(atPath: states.path)) == ["same", "..-..-x"])
    }

    @Test(.enabled(if: jq != nil && tmux != nil)) func theMainRecordIsKeptOnThePane() throws {
        let tmux = try #require(Self.tmux)
        let server = "elabrava-agent-\(UUID().uuidString.prefix(8))"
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
        let hook = try Run("copilot-cli")
        hook.environment["TMUX"] = "\(socket),1,0"
        hook.environment["TMUX_PANE"] = pane
        func options() throws -> [String: String] {
            Dictionary(
                uniqueKeysWithValues: try run(["show-options", "-p", "-t", pane]).split(separator: "\n").map {
                    let parts = $0.split(separator: " ", maxSplits: 1).map(String.init)
                    return (parts[0], parts.count > 1 ? parts[1] : "")
                })
        }
        let base: [String: Any] = ["sessionId": "s1", "cwd": "/work/my proj"]

        try hook.event(
            base.merging(["notification_type": "permission_prompt", "message": "Run x;"]) { $1 },
            arguments: ["notification"])
        var now = try options()
        #expect(now["@agent_state"] == "blocked")
        #expect(now["@agent_kind"] == "permission")
        #expect(now["@agent_app"] == "copilot-cli")
        #expect(now["@agent_title"] == "\"my proj\"")
        #expect(now["@agent_msg"]?.contains("Run x;") == true)
        let since = try #require(now["@agent_since"])
        try hook.event(base, arguments: ["agentStop"])
        now = try options()
        #expect(now["@agent_state"] == "done")
        #expect(now["@agent_kind"] == nil)
        #expect(now["@agent_msg"] == nil)
        #expect(Int(now["@agent_since"] ?? "") ?? 0 >= Int(since) ?? .max)
        try hook.event(base, arguments: ["sessionEnd"])
        #expect(try options().keys.filter { $0.hasPrefix("@agent_") }.isEmpty)
    }
}
