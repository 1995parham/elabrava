# tmux tabs

## Who shares it and why

A person who keeps their work in tmux sessions wants a tab for each session, with tmux exactly as in any terminal: its prefix key, its status bar, copy mode, menus and popups. Control mode (`tmux-control-mode.md`) cannot give that, because tmux draws none of these for a control client and its key bindings do not run on keys sent to a pane. So with `[tmux] tabs` each tab runs a plain tmux client, and the app only decides which session each tab attaches to. Both apps must open the same tabs and run the same command, so a session behaves the same in either.

## The data

- **The server** is tmux's default one: the socket `default` in `$TMUX_TMPDIR/tmux-<uid>`, else `/tmp/tmux-<uid>`. The app and each tab drop `TMUX` and `TMUX_PANE` from their environment: an app started from a tmux pane has them, and with them tmux goes to that pane's server and refuses to attach inside itself.
- **tmux** is the first `tmux` in `PATH`, then in `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`, because an app that the Dock starts gets launchd's short `PATH`.
- **The sessions** are the lines of `tmux list-sessions -F '#{session_name}'`, in tmux's order. No server, an error or no answer in 2 seconds is no session.
- **A tab's command**, run by the shell with `-c`: `exec 'tmux' new-session -A -s 'name'`, each word in single quotes (a `'` in it written as `'\''`). `-A` attaches to the session when it runs and makes it when it does not. An empty name gives `exec 'tmux' new-session`, and tmux names the session. `exec`, so the tab ends when its client ends.

## What each app does

1. **Settings.** `[tmux] tabs` (default false) turns it on. `[tmux] session` (default `"Main"`) is the session to make when none runs; an empty one is not valid.
2. **Launch.** With the tabs on and tmux found, the app opens one window with a tab for each session, titled with its name until tmux sets a title, in place of the saved session (`[session] restore`). The window takes the place of the first saved window. The tab of `[tmux] session` is selected, else the first. With no session it opens one tab for `[tmux] session`. Without tmux it opens the saved session or a shell, and says that tmux was not found.
3. **A new tab (⌘T, the tab bar's +).** A question names the running sessions and asks for a name, with Open (Return), Cancel (Escape) and Shell Tab. Open runs the tab's command with that name; Shell Tab opens the shell as without tmux. ⌘N and the control socket's `open` open the shell, as without tmux.
4. **The Dock.** A click on the Dock icon with no window open opens the session tabs again.
5. **The end of a tab.** Closing a tab hangs up on its client, which detaches; the session goes on. A detach (prefix d) or the end of the session ends the client, and the tab closes.

## Tests both apps need

- tmux is found in `PATH` first, then in the fixed folders, and not at all when it is in none.
- The command for a name, for an empty name, and for a name with `'`, `$` and `;`, which do not act in the shell.
- A real server with two sessions lists both in order, also when the environment holds another server's `TMUX`; a server that does not run lists none.
- The settings: the defaults, both keys read, an empty session refused.

## State

macOS has it (`TmuxTabs.swift`, `ElabravaApp+TmuxTabs.swift`), checked with a real tmux 3.8 on a private `TMUX_TMPDIR` in a test copy: a tab for each of two sessions, the prefix (`C-Space c`, `C-Space %`) and the status bar, a closed tab whose session goes on, and a launch with no session that made `Main`. The question of ⌘T is checked only as a made alert: agents may not type in it. Linux is not started.
