# elabrava-status, a Claude Code plugin

Reports Claude Code's state to [Elabrava](../../README.md#claude-code) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host.

```
/plugin install elabrava-status --marketplace 1995parham/elabrava
```

| Claude Code event | Report |
| --- | --- |
| SessionStart (not after a compaction) | idle |
| UserPromptSubmit, PostToolUse after a blocked state | working |
| PermissionRequest | blocked, kind permission, "Allow <tool>: <command, file or address>?", and waits for Allow, Always Allow or Deny on Elabrava's notice |
| Notification `elicitation_dialog` | blocked, kind question, with the question |
| Stop | done, with the start of the last answer |
| StopFailure | error, with the error |
| SessionEnd | clear, the subagents' records too |
| SubagentStart, SubagentStop | working, then done with the last message, as `id=sub/<type>-<id>` |

When Elabrava runs on the same Mac and the tab or pane is not in sight, the permission notice has **Allow** and **Deny**. When Claude Code suggests allow rules for the request (`permission_suggestions` entries of type `addRules` with behavior `allow`), the notice also has **Always Allow** and names the rules, such as `Bash(npm test:*)`; a click allows with exactly those entries as `updatedPermissions`, so Claude Code keeps the rules where it suggested. Other suggestions (a permission mode, working folders, deny rules) never go on: the notice shows rules, and a click must not change more than it shows. The hook waits for the click (at most 25 seconds; its own timeout is 40) and gives Claude Code the decision. With no click, a click on the notice itself, a dismissed notice, or no Elabrava, it prints nothing, and Claude Code asks in its own prompt.

The script is `scripts/elabrava-status.sh`; its header says how it reaches Elabrava. It needs `jq`. Its tests are `Tests/ElabravaCoreTests/ClaudeCodePluginTests.swift`.
