# Elabrava status for Amp

Reports Amp's state to [Elabrava](../../README.md#amp) with the program status protocol (OSC 7501): a mark on the tab's title, a notification when the tab is behind, the Dock badge, and a line in Window › Agents…, where Return goes to the agent's tmux pane, also on an ssh host. It is an Amp [plugin](https://ampcode.com/manual/plugins) ([API](https://ampcode.com/manual/plugin-api)), `elabrava.ts`, that runs `elabrava-status.sh` for each report.

Clone the repository (the script reads `../lib/elabrava-report.sh`, so keep the folders together), copy the plugin into Amp's system plugins, and reload Amp's configuration (`thread: reload configuration` in the CLI):

```sh
git clone https://github.com/1995parham/elabrava ~/.local/share/elabrava
mkdir -p ~/.config/amp/plugins
cp ~/.local/share/elabrava/integrations/amp/elabrava.ts ~/.config/amp/plugins/
```

The plugin runs `~/.local/share/elabrava/integrations/amp/elabrava-status.sh`; set `ELABRAVA_AMP_SCRIPT` to the script's path for a clone elsewhere.

| Amp event | Report |
| --- | --- |
| session.start | idle |
| agent.start (a prompt) | working |
| agent.end with status `done` | done |
| agent.end with status `error` | error |
| agent.end with status `cancelled` | idle |
| the plugin stops (Amp quits or reloads its configuration) | clear |

Amp has no event for a permission prompt or a question to the person, so a blocked report never comes, and the plugin does not handle tool.result, which would only undo a blocked state. It never handles tool.call either: that event waits for the plugin's decision, and this plugin only watches. Each report runs in the background after the one before it, so Amp never waits for it. The plugin reports nothing when it runs in an orb or on a runner (`executor.kind` is not `local`).

The plugin starts the script with `Bun.spawn` and an argument list, not with Amp's `$` template: the docs do not say whether `$` quotes what the template puts in. The thread id names the state file, and the last part of the workspace's folder is the title.

It needs `jq`, and in tmux `set -g allow-passthrough all`. The tests are in `Tests/ElabravaCoreTests/AgentIntegrationsTests.swift`: they run the script and check the plugin's events as text, without Bun.
