# Shell integration on a server

## Who shares it and why

People run ssh from a tab, often from a tmux pane on their own computer. The shell on the server can say what the app's own shell integration says (its prompts and commands with OSC 133, its folder with OSC 7), but a folder on a server is not a folder on this computer. Both apps must read a folder report with its host the same way, show the host wherever they show the folder, and never start a local shell in a server's folder. Both apps ship the same script for the server, `remote/elabrava.sh` in the shell integration's folder, so a person copies one file whichever app they use.

## The folder report

A folder report is OSC 7 (`file://host/path`, host and path percent-encoded), Kitty's `kitty-shell-cwd://host/path` (the path not encoded), or a bare path (OSC 9;9, OSC 1337 CurrentDir). The host runs from after `//` to the first `/`, and is percent-decoded.

- **This computer:** an empty host, `localhost` (in any case), or the computer's own name as `gethostname` gives it. A bare path is on this computer too.
- **Another host:** any other name. The app keeps the host and the path. The host loses its control characters (each becomes a space) and its Unicode format characters (direction marks, zero-width characters, but not the ZWNJ), and is trimmed; a host with nothing left is `?`.
- **No folder:** an empty report (tmux sends one for a pane that reported none), a report with no `/` after the host, a path that does not decode, and any other scheme.

The folder **as shown** is the path on this computer, and `host:path` (scp's form) on another host. A local folder never has that form, since it starts with `/`.

## What uses the folder

- **A new tab** (macOS ⌘T) starts in the folder of the tab in front only when it is on this computer and is a folder there; otherwise in the home folder.
- **The session and the closed tabs** (macOS ⇧⌘T) keep only a folder on this computer; a tab on a server is saved with no folder and no title (it opens as a local shell, and a title can name what runs on the server) and opens in the home folder.
- **The control socket's `list`** gives `folder` as shown (`web1:/var/log`) and `host`: the other host's name, or null on this computer. `open` takes only an absolute local folder, so a shown folder of a server is refused.
- **The commands** (`commands`, `output`, see [command output](command-output.md)) keep the folder as shown when the command starts.
- **The command palette's** "Go to Tab" line shows the folder as shown, with `~` for the home folder only on this computer.
- **The title** is the program's (OSC 0 or 2); the app adds no host. The script sets it. When ssh ends or its connection drops, the local shell reports a folder on this computer at its next prompt: a title that starts with `host:` for the host of the folder before it (as the script writes it) is then dropped, so the local tab does not keep the server's name. A title that comes after that is shown again. Behind tmux a pane's title comes before its folder, so the title of a local pane that becomes active stays.

## The script for a server

`remote/elabrava.sh`, sourced from `~/.bashrc` or `~/.zshrc` on the server. It needs only the shell: no program runs at a prompt, but tmux when a tmux pane's ssh agent is gone (5 below). It does nothing in a shell that is not interactive, in a shell other than bash or zsh, the second time it is sourced, in a zsh that the app started with its own integration, and in a bash that the app started while it reads the person's files. The app's own bash integration reads the same file in its local mode (`_elabrava_remote_local=1`): the host is bash's `HOSTNAME`, never replaced, and it writes no title (see [shell integration](shell-integration.md)).

At each prompt it writes, to standard output:

1. D with the exit status, when a command ran since the last prompt (not for an empty line).
2. OSC 7: `file://` with the host and `$PWD`, every byte but `[A-Za-z0-9/._~-]` as `%XX`. The host is `ELABRAVA_HOST`, else the shell's own name (`$HOST`, `$HOSTNAME`, `uname -n`). A name that the app would take for itself (empty, `localhost`, `localhost.*`) is replaced by the server's address from `SSH_CONNECTION`; with no `SSH_CONNECTION` (after `sudo -i` or `su -`, in a container) by the name with `.remote` after it (`localhost.remote`), which is never this computer's.
3. OSC 2: `host:folder`, with `~` for the home folder, without control characters. `ELABRAVA_TITLE=0` turns the titles off.
4. A at the start of the prompt and B at its end, in the prompt itself (zsh `%{…%}`, bash `\[…\]`), so a redraw writes them again; `P;k=s` after each line break of the prompt and at the start of PS2. A prompt that the person's own hooks set again at each prompt gets them again: the script's hook runs last.
5. Nothing for the ssh agent. But in a tmux pane whose agent is gone (when `TMUX` is set, `ELABRAVA_SSH_AGENT` is not `0` and `SSH_AUTH_SOCK` is not a socket), it takes tmux's (the session's, else the server's) when that is a socket, as [tmux-tabs.md](tmux-tabs.md) 19 says. This is the only program the script runs at a prompt, and only then; with `SSH_AUTH_SOCK` unset it tries once in a shell. An ssh tab of Elabrava gives the session a link that each connection points again, so a shell that started before a reconnection gets the agent back at its next prompt.

Before each command it writes C with `cmdline_url` (the command line's first 1024 bytes, encoded as in OSC 7) and OSC 2 `host: program`, with only the program's name: no arguments and no variables set before it, which can hold a secret. zsh does it in `preexec`; bash from PS0, so only bash 4.4 and later reports commands. bash reads the line from its history: a command that did not go into the history (a leading space with `HISTCONTROL=ignorespace` or `ignoreboth`, a repeat with `ignoredups`, anything after `set +o history`) leaves `HISTCMD` as it was at the prompt, and then C goes without `cmdline_url`, never with the line before it. An older bash writes the prompt marks, OSC 7 and the title only: it cannot tell a command from an empty line, and a D for an empty line would make tmux end a command that is long over.

The function `elabrava_notify TITLE [BODY]` writes OSC 777 `notify;TITLE;BODY` (no `;` in the title, no control characters in either). When `TMUX` is set or `TERM` starts with `tmux` or `screen`, it goes in tmux's passthrough, `ESC P tmux; ESC ESC ] 777 ; … BEL ESC \`.

The function `elabrava_status STATE [key=value …]` writes a [program status](program-status.md) report (OSC 7501), so any program on the server can say what it does: `elabrava_status working progress=40 app=cargo title='Build'`.

- **STATE** is `idle`, `working`, `done`, `blocked`, `error` or `clear`.
- **The keys** are `kind` (`permission`, `question` or `auth`), `progress` (0 to 100), `id` (up to 8 names joined by single slashes, at most 128 bytes), `app` (a name), `title` and `msg`. A name is 1 to 32 bytes of `[A-Za-z0-9_.+-]`, as the protocol's. `title` and `msg` are given as plain text: the function puts each control character as a space and writes them in base64 with the shell alone, no other program. A title longer than 192 bytes and a message longer than 2048 bytes are refused, as the terminal would drop the report.
- **The report** has the keys in a fixed order, `state`, `kind`, `progress`, `id`, `app`, `title`, `msg`, with the empty ones left out; a key given twice keeps its last value. It ends with BEL.
- **The pane:** when `TMUX_PANE` is tmux's pane id (`%` and 1 to 9 digits), an OSC 7502 `pane=…` comes right before it ([remote-program-status.md](remote-program-status.md)).
- **Behind tmux** (as `elabrava_notify` decides) both go in one passthrough: `ESC P tmux; ESC ESC ] 7502 ; pane=%3 BEL ESC ESC ] 7501 ; state=done:app=claude-code BEL ESC \`. Otherwise they are written as they are.
- **A refusal:** no state, an unknown state, an argument with no `=`, an unknown key or a value outside its form writes nothing, says why on standard error (`elabrava_status: unknown key in 'foo=1' …`) and returns 2.

## What reaches the app

Straight over ssh, every sequence reaches the app as from a local shell: the marks, the commands and their output, the notification after a long command, the folder (with its host) and the title.

The marks nest, though. The local shell marks `ssh server` as a command, and the server's first prompt (its A) ends that command's record: it gets no exit status and a duration of a few seconds, and a long ssh session never counts as a long command. When ssh ends, the local shell's D, with ssh's exit status, goes to the server's last command, so a session that ends with a dropped connection gives that command ssh's 255.

Behind tmux, tmux reads the shell's sequences for its own panes. Measured with tmux 3.8:

| Sequence | Reaches the app |
| --- | --- |
| OSC 7 | Only with `set-titles on` and the `osc7` terminal feature (`set -as terminal-features ',xterm-256color:osc7'`). tmux then sends the folder of the active pane as the shell sent it, host included, and sends it again when another pane becomes active (an empty report for a pane that sent none). |
| OSC 2 | tmux sets the pane's title; with `set-titles on` the terminal's title is `set-titles-string`, which shows the pane's title as `#T` (in the default string) or `#{pane_title}`. |
| OSC 133 | No. tmux keeps the marks for its copy mode and its `pane_command_*` formats and `pane-command-finished` hook. Through the passthrough they would reach the app, but the rows are tmux's drawing on the alternate screen, where the app keeps no commands, so the script does not send them there. |
| OSC 9;4 | Only with the `progressbar` terminal feature. |
| OSC 9, OSC 777 | No. Through the passthrough (`allow-passthrough on`) they do, from a pane that shows; `all` also from one that does not. |
| OSC 7501 | No. Through the passthrough it does; a program on the server must wrap it itself, as `elabrava_status` does. The shell's next prompt does not clear its record (the prompt's A does not reach the app). |
| BEL | Yes, as tmux's bell (`bell-action`). |

A tmux on the server inside a tmux on this computer needs the passthrough twice; the script wraps once.

## The tests every app must have

1. `file://web1/var/log`: host `web1`, path `/var/log`, no local folder, shown `web1:/var/log`.
2. `kitty-shell-cwd://web1/a b`: host `web1`, path `/a b`. `file://db%2D1.example/srv/%C3%A9`: host `db-1.example`, path `/srv/é`.
3. A host with an escape, `[` and a right-to-left override (`we%1B%5Bb1%E2%80%AE`) is `we [b1`; a host of only a BEL is `?`.
4. `file://mac.local/tmp` with the name `mac.local`, `file:///tmp`, `file://LOCALHOST/tmp` and `/tmp`: path `/tmp` with no host.
5. An empty report, `file://web1` and `file://web1/%`: no folder.
6. A terminal that hears `file://localhost/tmp`, then `file://web1/var/log`, then an empty OSC 7: local folder `/tmp`, then no local folder and host `web1`, then no folder.
7. A command started after `file://web1/srv`: its folder is `web1:/srv`.
8. `list` for a tab that heard `file://web1/tmp` gives `"folder": "web1:/tmp"` and `"host": "web1"`; the new tab beside it and the session have no folder for it. After `file://localhost/tmp`: `"/tmp"`, a null host, and the new tab starts in `/tmp`.
9. A terminal that hears `file://web1/var/log` and the title `web1: tail`, then `file://localhost/tmp`: the title is empty; then the title `vim`: `vim`. After the title `web1:~` and `file://web1/root`, the title `mac : Main` and then `file:///tmp`: the title stays `mac : Main`.
10. The session for a tab that heard `file://web1/tmp` keeps no title.
11. The script in zsh and in bash 4.4 or later, on a pseudo terminal with `ELABRAVA_HOST=web1`: after `cd /tmp` the folder is `/tmp` on `web1` and the title `web1:/tmp`; `cd /tmp`, an empty line and `false` give two commands, ended with 0 and 1, and the person's prompt shows.
12. The script in bash 4.4 or later with `HISTCONTROL=ignoreboth`: `false`, then ` PASS=secret true --password=secret`, then `set +o history` and `true x` give the command lines `false`, empty, `set +o history` and empty; a title `web1: false`, and no title with `secret`.
13. The script in zsh, bash 3.2 and bash 4.4 or later with `LANG=en_US.UTF-8`, after `cd 'é b|c'`: the folder ends in `/é b|c`.
14. The script in bash with `HOST=localhost` and no `ELABRAVA_HOST`: with `SSH_CONNECTION=10.0.0.1 50000 10.0.0.2 22` the host is `10.0.0.2`; without it, `localhost.remote`. Neither is a local folder.
15. The script in bash 3.2: the folder and the prompts, no command.
16. `elabrava_status` in zsh, bash 3.2 and bash 4.4 or later, with no terminal: `working app=cargo progress=40 title=Build<TAB>all id=build/test` writes exactly `ESC ] 7501 ; state=working:progress=40:id=build/test:app=cargo:title=QnVpbGQgYWxs BEL`, whose title reads `Build all`; with `TMUX` set and `TMUX_PANE=%3`, `done app=claude-code` writes exactly `ESC P tmux; ESC ESC ] 7502 ; pane=%3 BEL ESC ESC ] 7501 ; state=done:app=claude-code BEL ESC \`; with `TMUX_PANE=%3;x` and no `TMUX`, `idle` writes only `ESC ] 7501 ; state=idle BEL`; `blocked kind=question msg=تمام شد` writes `msg=2KrZhdin2YUg2LTYrw==`, read back as `تمام شد`; `done foo=1`, `sleeping`, `blocked kind=nap`, `working progress=101`, `done id=a//b` and no argument write nothing, return 2 and say why on standard error.
17. The script in zsh, bash 3.2 and bash 4.4 or later on a pseudo terminal, with `TMUX` set and a fake tmux whose session value is removed (`-SSH_AUTH_SOCK`) and whose server value is a socket: while `SSH_AUTH_SOCK` is a socket no tmux runs; after `SSH_AUTH_SOCK=/nowhere/agent.1` the next prompt gives the server's socket, after asking the session and then the server; with `ELABRAVA_SSH_AGENT=0` and another dead path nothing runs; with `SSH_AUTH_SOCK` unset after a try nothing runs.

## How each app does it

- **macOS:** `ShellFolder` and `ShellIntegration.shellFolder(fromReport:)` in `Sources/ElabravaCore/ShellFolder.swift`, `Terminal.shellFolder` and `Terminal.folderChanged` (the title a server left) in `Terminal+Shell.swift`; `Terminals.info` gives `folder` and `host`, and `SessionKeeper.title(of:view:)` the title a tab is kept with. The script is `Support/shell-integration/remote/elabrava.sh`, in `Contents/Resources/shell-integration/remote/` of the app.
- **Linux:** not started.

## Where it stands

macOS has it, with tests 1 to 7, 9 and 11 to 16 in `Tests/ElabravaCoreTests/RemoteShellTests.swift`, test 17 in `Tests/ElabravaCoreTests/SSHAgentTests.swift` and tests 8 and 10 in `Tests/ElabravaUITests/TerminalsRemoteFolderTests.swift`. The table above was measured on 2026-12-04 with a private tmux 3.8 inside a test copy, with local bash and zsh standing in for a server. Not yet run on a real server, and bash 4.4 to 5.0 (PS0 with a `PROMPT_COMMAND` string) was not tried. `elabrava_status` came on 2026-12-06; its bytes are tested, but it has not reached the app through a real tmux yet. Linux: not started.
