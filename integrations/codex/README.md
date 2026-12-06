# Elabrava status for OpenAI Codex

Reports Codex's state to [Elabrava](../../README.md#codex) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host. It uses Codex's [hooks](https://developers.openai.com/codex/hooks).

Clone the repository (the script reads `../lib/elabrava-report.sh`, so keep the folders together):

```sh
git clone https://github.com/1995parham/elabrava ~/.local/share/elabrava
```

Then put the hooks of [`hooks.json`](hooks.json) into `~/.codex/hooks.json` (merge them with the hooks you have), open Codex and trust them with `/hooks`. Codex asks again after each change to the script.

| Codex event | Report |
| --- | --- |
| SessionStart (not after a compaction) | idle |
| UserPromptSubmit, PostToolUse after a blocked state | working |
| PermissionRequest | blocked, kind permission, with the request's description or "Allow <tool>?" |
| Stop | done |
| PostModelRequest with `status` `failed` (main agent only) | error, with the error |
| Interrupt | idle |
| SessionEnd | clear |

Codex has no hook for a question to the person, so a blocked report with kind question never comes. SubagentStart and SubagentStop are not mapped yet: subagents get no record of their own.

Without hooks, Codex's `notify` program can run the script: `notify = ["/bin/bash", "/Users/you/.local/share/elabrava/integrations/codex/elabrava-status.sh"]` in `~/.codex/config.toml`, with the full path (`notify` is a program and its arguments, not a shell command). Codex passes it only `agent-turn-complete`, so it reports only done.

The script is `elabrava-status.sh`. It needs `jq`, and in tmux `set -g allow-passthrough all`. Its tests are `Tests/ElabravaCoreTests/AgentIntegrationsTests.swift`.
