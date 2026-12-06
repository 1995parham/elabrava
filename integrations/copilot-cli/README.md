# Elabrava status for GitHub Copilot CLI

Reports Copilot CLI's state to [Elabrava](../../README.md#github-copilot-cli) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host. It uses Copilot CLI's [hooks](https://docs.github.com/en/copilot/reference/hooks-configuration) ([how-to](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/use-hooks)).

Clone the repository (the script reads `../lib/elabrava-report.sh`, so keep the folders together) and copy the hooks file into Copilot's user hooks folder; Copilot CLI reads it when it starts:

```sh
git clone https://github.com/1995parham/elabrava ~/.local/share/elabrava
mkdir -p ~/.copilot/hooks
cp ~/.local/share/elabrava/integrations/copilot-cli/elabrava.json ~/.copilot/hooks/
```

| Copilot CLI event | Report |
| --- | --- |
| sessionStart | idle |
| userPromptSubmitted, postToolUse after a blocked state | working |
| notification `permission_prompt` | blocked, kind permission, with its message |
| notification `elicitation_dialog` | blocked, kind question, with its message |
| agentStop | done |
| errorOccurred, unless `recoverable` | error, with the error's message |
| sessionEnd | clear |

The hooks use the camelCase events, whose input does not name the event, so each command gives its event to the script as an argument. Subagents (subagentStart, subagentStop) get no record of their own: subagentStart has no agent id to pair with its stop.

The script is `elabrava-status.sh`. It needs `jq`, and in tmux `set -g allow-passthrough all`. Its tests are `Tests/ElabravaCoreTests/AgentIntegrationsTests.swift`.
