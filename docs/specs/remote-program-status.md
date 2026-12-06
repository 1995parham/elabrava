# Program status from a tmux pane on an ssh host (OSC 7502)

## Who shares it and why

Coding agents run in tmux panes, on this computer and on servers reached over ssh. [Program status](program-status.md) (OSC 7501) lets each say what it does, and the agents view lists them, with Return going to the pane. On this computer a program reaches the control socket's `status` with its `pane` (`tmux-tabs.md`, 16). On a server it cannot: the socket is on this computer, and OSC 7501 has no key for a pane, so the app sees a report of the whole ssh tab, with no pane to show and none to go to. Both apps must read the same companion sequence, keep the record with its pane, and reach the host's tmux the same way, so an agent on a server reports and is found as one on this computer is.

This is Elabrava's own sequence until the program status protocol has a key for the pane; a proposal for that key is in [`docs/proposals/program-status-pane.md`](../proposals/program-status-pane.md). When the protocol has one, both apps read it too, and this sequence stays for programs that send it.

## The sequence

`ESC ] 7502 ; pane=%3 ST` (ST is `ESC \` or BEL) names the tmux pane that the next OSC 7501 report of the same terminal comes from.

- **The body** is `key=value` pairs parted by `:`, as OSC 7501's. `pane` is tmux's pane id, `#{pane_id}`: `%` and 1 to 9 ASCII digits. The last `pane` wins. Other keys are kept for later revisions and ignored; a body with no valid `pane` is ignored whole.
- **The next report:** the pane goes to the first OSC 7501 report (a state or a `clear`) that comes after it, within 1 second; a later OSC 7502 replaces it. A report takes it once. A pane not taken within 1 second is forgotten, so a lost report never gives its pane to an unrelated one.
- **Which tmux:** the pane is one of the tmux server that the tab is a client of: the default server on this computer for a local tab, the host's for a tab the app opened for an ssh host (`tmux-tabs.md`, 3). Any other tab's panes are checked against the default server, as a local tab's.
- **The write:** a program sends both sequences in one write. Inside tmux each goes in tmux's passthrough (`allow-passthrough all`, or `on` for a pane that shows), both in one DCS so tmux passes them together: `ESC P tmux; ESC ESC ] 7502 ; pane=%3 BEL ESC ESC ] 7501 ; state=done:app=claude-code BEL ESC \`.
- **No query.** A program cannot ask for OSC 7502; it may send it to any terminal, which ignores an OSC it does not know.

## The records

The record is a pane's record of [program status](program-status.md), records 7 and 8, as if the control socket's `status` had named the pane: one record per pane and id, a `clear` reaches only its pane, it never follows the tab's foreground group, and showing the tab marks a done or error record seen instead of removing it.

## A host's tmux

A tab the app opens for an ssh host (`tmux-tabs.md`, 3) runs ssh as the master of a shared connection, and the app runs tmux on the host over it:

- **The tab's ssh** gets `-o ControlMaster=auto -o ControlPath=<state folder>/ssh/%C -o ControlPersist=no`. `%C` is ssh's hash of the destination, so the path stays under the 104 bytes of a Unix socket and each destination has its own. The folder is made 0700 when the tab opens. The first tab of a destination is the master, a second shares it, and the master ends with its tab. With no state folder (a test copy) the tab shares nothing.
- **A command on the host** is `ssh -o ControlMaster=no -o ControlPath=… -o BatchMode=yes -T -- <host> 'exec "${SHELL:-/bin/sh}" -lc '"'"'tmux -u …'"'"''`: tmux as the host's login shell finds it, every argument quoted, a bare `;` left as tmux's separator. It never becomes a master and never asks for a password; with no master it makes its own connection only when keys allow it.
- **The panes:** when the agents view, the menu bar's item or `agents` needs the windows (program status, What each app does, 7), and at the looks of program status 11, the app asks each host that has a tab, off the main thread, with a limit of 5 seconds: `list-panes -a -F` with the fields of program status 7, the agents' pane options with them. A host's answer names its panes' windows, and the records of a pane it no longer lists go from that host's tabs. No answer changes nothing.
- **The options:** each pane of the host's answer that has `@agent_state` becomes a record of that pane in the host's tab (the first, when two tabs show one host), by the rules of program status, records 9: any session of the host, since the tab's client cannot be asked which one it shows. `@agent_since` is the host's clock, put on this computer's records' clock as it stands; a host whose clock is ahead gives now. A pane whose `working` or `blocked` options outlived their agent (its command is a shell, program status, records 9) gives no record, and the app unsets its options on the host over the shared connection, off the main thread, with a limit of 5 seconds, the same `if-shell` condition on the command keeping an agent that started since; a record of a host's pane dismissed in the agents view unsets its options there too, with no condition. With no shared connection nothing is unset.
- **The place:** a host's pane is named by its window and then the host in brackets, `Main: 2 claude (death-star)`; before the host named it, by the tab's title and the pane, as a local pane. The control socket's `agents` gives `host` (null for a local pane and a tab's own record).
- **A notice's sight:** whether the tab's client shows a pane (program status, What each app does, 2) is asked of the host over the shared connection, as the panes are, with the limit of 1 second that program status gives; with no shared connection the tab's rule decides.
- **The preview** of a selected host's pane in the agents view (program status, What each app does, 7) runs `capture-pane -p -J -S -40 -t <pane>` on the host over the shared connection, off the main thread, with a limit of 5 seconds; with no shared connection (no state folder) there is no preview.
- **A reply** to a selected host's pane in the agents view (program status, What each app does, 7), or by `ctl reply` with its `host` (13), runs `send-keys -t <pane> -l -- <text> ; send-keys -t <pane> Enter` on the host over the shared connection, off the main thread, with a limit of 5 seconds; with no shared connection it is not sent and the line says so.
- **Return** (or a click on a notice) shows the tab and runs `select-window -t <window> ; select-pane -t <pane>` on the host, over the shared connection.
- **Keys are never typed** into the tab's tmux client to do any of this; a reply goes to the pane by `send-keys -t`, never through the client.

## Security

- The sequence only names a pane for a report the program could send anyway; it reaches nothing the program could not reach before.
- The pane is checked before use: only `%` and digits, so it cannot carry a tmux command or a shell word.
- The shared connection's socket is in the state folder (0700), the user's only, as the control socket is. A command on the host runs as the person, on the host they chose to open, with tmux arguments the app builds; nothing from the program's report goes into it but the checked pane and tmux's own window names, each as one quoted argument.
- A reply's text is what the person typed in the agents view, or what a program of the user's gave `ctl reply` (program status, Security), with its control characters gone, sent as one quoted argument with `-l`: it reaches the pane as typed text and Enter, never as a tmux command or a shell word on the host.

## The tests every app must have

- The sequence: `7502;pane=%3` gives `%3`; `%123456789` is kept; `session=Main:pane=%1:pane=%7` gives `%7`; `pane=3`, `pane=%`, `pane=%3a`, `pane=%1234567890`, a pane with a Persian digit, an empty body, `75021;pane=%3`, OSC 6 and OSC 7501 give none.
- The next report: named at 10, taken at 10.5 gives the pane, a second take nothing; `%3` at 20 then `%4` at 20.2 taken at 21.2 gives `%4`; named at 30, taken at 31.01 nothing; named at 40, taken at 39 nothing.
- In a tab: OSC 7502 `%3` then done gives a record of `%3` and the mark `✓`; a working report after it is the tab's own; showing the tab keeps the `%3` record, seen; a pane named 2 seconds before a report is not taken.
- The tab's ssh: with a ControlPath its arguments start `-o ControlMaster=auto -o ControlPath=/s/ssh/%C -o ControlPersist=no -t -- host`, and the remote command still runs tmux; without one, `-t -- host`. The path in a state folder `/s/elabrava` is `/s/elabrava/ssh/%C`, and the folder is made 0700.
- A command on the host: the arguments before the remote command are `-o ControlMaster=no -o ControlPath=/s/ssh/%C -o BatchMode=yes -T -- death-star`; the remote command, run by a fake login shell, gives tmux `-u`, `select-window`, `-t`, `=it's Main:2`, `;`, `select-pane`, each whole.
- The host's panes through a fake ssh: `%3` in `Main: 2 claude` with working options since 1700000000 and `%9` in `Work: 0 zsh` with none; no ssh gives none.
- A host's options: a host's tab with no record, and a fake ssh that lists `%7` in `Main: 0 zsh` done with the title `api` and the message `تمام شد` since 990, at a wall clock of 1000 and an uptime of 500, gives the record `Main: 0 zsh (death-star)`, `done · api · تمام شد`, since 490.
- The place: a host's tab gives its pane records the host and its own record none; the key of `%3` on `death-star` is `death-star %3`, so a local `%3` is another pane; named, `Main: 2 claude (death-star)`; before, `death-star %3`; `agents` gives `host`.
- The preview of `%3` on `death-star` through a fake ssh: ssh gets `-o ControlMaster=no -o ControlPath=…` first, and the host's tmux `-u capture-pane -p -J -S -40 -t %3`; its lines come back cleaned; no ssh gives none.
- A reply to `%3` on `death-star` through a fake ssh: ssh gets `-o ControlMaster=no -o ControlPath=…` first, and the host's tmux `-u send-keys -t %3 -l -- <text> ; send-keys -t %3 Enter`, the text whole with its quotes and a trailing `;` as `\;`; no ssh is not sent.
- Options left behind on a host through a fake ssh: `%7` with `blocked` options and the command `bash` gives no record, and a second ssh call runs the host's tmux `-u if-shell -F -t %7 '#{==:#{pane_current_command},bash}' …` over the shared connection; the unset of a dismissed `%3` has no `if-shell`.
- Return on a host's pane runs ssh with the shared connection's arguments and `select-window -t =Main:2`, never the local tmux.

## Where it stands

macOS has it from 2026-12-06. Linux not started. Not proven on a real host yet (`docs/not-proven.md`).
