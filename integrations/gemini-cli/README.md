# Elabrava status for Gemini CLI

Reports Gemini CLI's state to [Elabrava](../../README.md#gemini-cli) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host. It uses Gemini CLI's [hooks](https://geminicli.com/docs/hooks/) ([reference](https://geminicli.com/docs/hooks/reference/)).

Clone the repository (the script reads `../lib/elabrava-report.sh`, so keep the folders together):

```sh
git clone https://github.com/1995parham/elabrava ~/.local/share/elabrava
```

Then put the `hooks` of [`settings.json`](settings.json) into `~/.gemini/settings.json` (merge them with the hooks you have). `/hooks panel` in Gemini CLI shows them and how they ran.

| Gemini CLI event | Report |
| --- | --- |
| SessionStart | idle |
| BeforeAgent, AfterTool after a blocked state | working |
| Notification `ToolPermission` | blocked, kind permission, with its message |
| AfterAgent | done |
| SessionEnd | clear |

Gemini CLI has no hook for a failed turn or for a question to the person, so error and a blocked report with kind question never come. Gemini CLI parses a hook's output as JSON, so the script prints `{}` and nothing else.

The script is `elabrava-status.sh`. It needs `jq`, and in tmux `set -g allow-passthrough all`. Its tests are `Tests/ElabravaCoreTests/AgentIntegrationsTests.swift`.
