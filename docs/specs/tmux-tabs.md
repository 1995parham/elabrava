# tmux tabs

## Who shares it and why

A person who keeps their work in tmux sessions wants a tab for each session, with tmux exactly as in any terminal: its prefix key, its status bar, copy mode, menus and popups. Control mode (`tmux-control-mode.md`) cannot give that, because tmux draws none of these for a control client and its key bindings do not run on keys sent to a pane. So with `[tmux] tabs` each tab runs a plain tmux client, and the app only decides which session each tab attaches to. The same person keeps tmuxp layouts and a list of ssh hosts, and wants to open them as tabs the same way, as rofi's tmuxp and ssh modes do on Linux. Both apps must open the same tabs and run the same command, so a session behaves the same in either.

## The data

- **The server** is tmux's default one: the socket `default` in `$TMUX_TMPDIR/tmux-<uid>`, else `/tmp/tmux-<uid>`. The app and each tab drop `TMUX` and `TMUX_PANE` from their environment: an app started from a tmux pane has them, and with them tmux goes to that pane's server and refuses to attach inside itself.
- **tmux** is the first `tmux` in `PATH`, then in `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`, because an app that the Dock starts gets launchd's short `PATH`.
- **The sessions** are the lines of `tmux list-sessions -F '#{session_name}'`, in tmux's order. No server, an error or no answer in 2 seconds is no session.
- **A tab's command**, run by the shell with `-c`: `exec 'tmux' new-session -A -s 'name'`, each word in single quotes (a `'` in it written as `'\''`). `-A` attaches to the session when it runs and makes it when it does not. An empty name gives `exec 'tmux' new-session`, and tmux names the session. `exec`, so the tab ends when its client ends.
- **tmuxp's layouts** are the `.yaml`, `.yml` and `.json` files, not hidden, by name, in the first folder that exists of `$TMUXP_CONFIGDIR`, `$XDG_CONFIG_HOME/tmuxp` (`~/.config/tmuxp` without it) and `~/.tmuxp`, as tmuxp looks. tmuxp is found as tmux is; without it there are no layouts. A layout's session is its top-level `session_name` (in YAML the first line that starts with it, without quotes, `''` in single quotes being one `'`, or a ` #` comment). A name with a `$` is not known, because tmuxp expands it.
- **A layout's command:** `'tmux' has-session -t '=session' 2>/dev/null || 'tmuxp' load -y -d 'path'; ` and then the session's command. So tmuxp loads the layout only when its session does not run, without attaching or asking, and the tab attaches as any session's tab. A layout whose name is not known runs `exec 'tmuxp' load -y 'path'`, and tmuxp attaches.
- **ssh's hosts** are the names of the `Host` lines of `~/.ssh/config`, with each `Include` read in its place (`~` is the home folder, a relative path is in `~/.ssh`, a pattern is expanded with `glob`, at most 16 files deep). The keyword is in any case, followed by spaces or `=`; a word in double quotes is one word; `#` starts a comment. A name with `*` or `?`, or that starts with `!`, is a pattern, not a host. A host is the first name of its line that no earlier line gave; the others on the line find it too.
- **A host's command:** `export TERM=xterm-256color; exec ssh -t -- 'host' 'remote'`, where `remote` is `exec "${SHELL:-/bin/sh}" -lc '…'`: the host's login shell finds tmux (a Mac's Homebrew tmux is only in a login shell's `PATH`), runs `exec tmux new-session -A -s 'session'` with `[tmux] session`, and runs `exec "${SHELL:-/bin/sh}" -l` when the host has no tmux. The host needs a POSIX shell. `TERM` is set in the command, because the tab's shell runs it with `-c`, where the zsh integration's `ssh` function is not loaded; `[shell_integration] ssh_terminfo` does not apply.

## What each app does

1. **Settings.** `[tmux] tabs` (default false) turns it on. `[tmux] session` (default `"Main"`) is the session to make when none runs; an empty one is not valid.
2. **Launch.** With the tabs on and tmux found, the app opens one window with a tab for each session, titled with its name until tmux sets a title, in place of the saved session (`[session] restore`). The window takes the place of the first saved window. The tab of `[tmux] session` is selected, else the first. With no session it opens one tab for `[tmux] session`. Without tmux it opens the saved session or a shell, and says that tmux was not found.
3. **A new tab (⌘T, the tab bar's +).** The command palette's view over the tab in front, with the placeholder "Open a session, a tmuxp layout or an ssh host", lists the running sessions (marked Session), the layouts (tmuxp, with their session and whether it runs), the hosts (ssh) and Shell Tab, in that order, the lines opened before first. The query ranks them as the command palette does (the layout's session and the host's other names are keywords). A query that, trimmed, is not a running session's name adds "New Session “name”" as the last line, the only one when nothing else matches. Return or a click opens the line in a new tab beside the tab in front, titled with the session, the layout's session or the host until the program sets a title; Escape closes the list. Shell Tab opens the shell as without tmux. With no window, ⌘T opens the session tabs as at launch. ⌘N and the control socket's `open` open the shell, as without tmux.
4. **The Dock.** A click on the Dock icon with no window open opens the session tabs again.
5. **The end of a tab.** Closing a tab hangs up on its client, which detaches; the session goes on. A detach (prefix d) or the end of the session ends the client, and the tab closes.

## Tests both apps need

- tmux is found in `PATH` first, then in the fixed folders, and not at all when it is in none.
- The command for a name, for an empty name, and for a name with `'`, `$` and `;`, which do not act in the shell.
- A real server with two sessions lists both in order, also when the environment holds another server's `TMUX`; a server that does not run lists none.
- The settings: the defaults, both keys read, an empty session refused.
- tmuxp's folder by the environment; the layouts of a folder (the kinds, hidden files left out, by name); a layout's session in YAML (quotes, `''`, a comment, a nested `session_name`, a `$`) and in JSON.
- A layout's command, run by `/bin/sh` with a fake tmux and tmuxp: tmuxp loads when the session does not run, not when it does, and the tab attaches either way.
- The hosts of a config with includes (relative, `~`, a glob in order, an include of the config itself), `Host=name` and `Host = name`, patterns, a quoted name, a comment and a name given twice.
- A host's command, run by `/bin/sh` with a fake ssh and a fake host shell: `TERM`, `-t -- host`, and tmux on the host with a session name that holds a `'`.
- The list: its lines and their order and kinds, the line ids back to what they open, the recently opened first, "New Session" last, alone, or not there for a running session's name.

## State

macOS has it (`TmuxTabs.swift`, `TmuxLayouts.swift`, `SSHHosts.swift`, `TmuxPicker.swift`, `ElabravaApp+TmuxTabs.swift`), checked with a real tmux 3.8 on a private `TMUX_TMPDIR` in a test copy: a tab for each of two sessions, the prefix (`C-Space c`, `C-Space %`) and the status bar, a closed tab whose session goes on, and a launch with no session that made `Main`. ⌘T's list is checked with its view in no window and with each line's command; agents may not type in the app's own list. Linux is not started.
