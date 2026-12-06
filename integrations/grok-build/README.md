# Elabrava status for Grok Build

Reports the state of xAI's Grok Build TUI (`grok`) to [Elabrava](../../README.md#grok-build) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host. It uses Grok Build's [hooks](https://docs.grok.com/build/features/hooks).

Clone the repository (the script reads `../lib/elabrava-report.sh`, so keep the folders together) and copy the hooks file into Grok Build's personal hooks folder; `/hooks` in the extensions modal shows them:

```sh
git clone https://github.com/1995parham/elabrava ~/.local/share/elabrava
mkdir -p ~/.grok/hooks
cp ~/.local/share/elabrava/integrations/grok-build/hooks.json ~/.grok/hooks/elabrava.json
```

| Grok Build event | Report |
| --- | --- |
| SessionStart | idle |
| UserPromptSubmit | working |
| Stop | done |
| StopFailure (the turn ended with an API error) | error |
| SessionEnd | clear |

The docs say only that Notification fires when "the agent sends a notification": they name no fields and do not say that it covers a permission prompt or a question, so it is not mapped and a blocked report never comes. With no blocked state, PostToolUse has nothing to undo and is not mapped either. PermissionDenied is a denied tool call, not a wait for the person. StopFailure names no error in its input, so the error report has no message. Subagents (SubagentStart, SubagentStop) get no record of their own.

Grok Build also reads the hooks in Claude Code's `.claude/settings.json` and Cursor's `.cursor/hooks.json`. The Claude Code plugin's hooks live in the plugin, not in those files, and the docs do not say that Grok Build runs a Claude Code plugin's hooks.

The script is `elabrava-status.sh`. It needs `jq`, and in tmux `set -g allow-passthrough all`. Its tests are `Tests/ElabravaCoreTests/AgentIntegrationsTests.swift`.
