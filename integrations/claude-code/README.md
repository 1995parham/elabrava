# elabrava-status, a Claude Code plugin

Reports Claude Code's state to [Elabrava](../../README.md#claude-code) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host.

```
/plugin install elabrava-status --marketplace 1995parham/elabrava
```

| Claude Code event | Report |
| --- | --- |
| SessionStart (not after a compaction) | idle |
| UserPromptSubmit, PostToolUse after a blocked state | working |
| PermissionRequest | blocked, kind permission, "Allow <tool>?" |
| Notification `elicitation_dialog` | blocked, kind question, with the question |
| Stop | done |
| StopFailure | error, with the error |
| SessionEnd | clear, the subagents' records too |
| SubagentStart, SubagentStop | working, then done with the last message, as `id=sub/<type>-<id>` |

The script is `scripts/elabrava-status.sh`; its header says how it reaches Elabrava. It needs `jq`. Its tests are `Tests/ElabravaCoreTests/ClaudeCodePluginTests.swift`.
