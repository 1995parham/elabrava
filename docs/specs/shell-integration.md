# Shell integration

## Who shares it and why

Both apps start the person's shell with hooks of their own, so that the shell tells the terminal where each prompt and each command starts and ends (OSC 133) and which folder it is in (OSC 7), with no change to the person's files. [Command output](command-output.md), the blocks, ⌘T's folder, the notification after a long command and ssh's `TERM` ([terminfo](terminfo.md)) all need it. zsh, bash and fish get it, each in its own way, and the person's startup files run as they do in any other terminal. The Linux app's default shell is often bash, so bash and fish matter more there than on macOS.

## The settings

- `[shell_integration] enabled` (a boolean, `true` by default): with `false`, the app starts the shell as it is, with no variable and no argument of the integration's.
- `[shell_integration] notify_after` and `ssh_terminfo` (see the README and [terminfo](terminfo.md)) work in all three shells.

## What each shell writes

1. A at the start of each prompt and B at its end, so a redraw writes them again (zsh and bash put them in the prompt itself); `P;k=s` before each further line of the prompt and before the continuation prompt.
2. C before each command, with `cmdline_url`: the command line as typed, its first 1024 bytes, every byte but `[A-Za-z0-9/._~-]` as `%XX` (fish's own marks use fish's URL escaping, which the app decodes the same). An empty line writes no C.
3. D with the exit status when the command ends, before the next A. No D for an empty line.
4. OSC 7 at the first prompt and whenever the folder may have changed: `file://` with the host's own name (`gethostname`) and the folder, both encoded as above.
5. No title: the program in front sets one if it wants.

## How each shell gets in

- **zsh:** `ZDOTDIR` is the integration's `zsh` folder; its `.zshenv` puts the person's `ZDOTDIR` back first (it waits in `ELABRAVA_ZSH_ZDOTDIR`), reads their `.zshenv`, and in an interactive shell loads the hooks, which go in at the first prompt, after the person's theme. zsh then reads `.zprofile`, `.zshrc` and `.zlogin` from the person's folder. Also for a tab that runs a command.
- **bash, POSIX way** (every bash but Apple's `/bin/bash`): the shell starts as a login shell (`-bash`) with `--posix`, `ENV` naming the integration's `bash/elabrava.bash` and `ELABRAVA_BASH_INJECT=posix`. A bash in POSIX mode reads only `$ENV`. The script takes `ENV` and `ELABRAVA_BASH_INJECT` out of the environment (a person's own `ENV` waits in `ELABRAVA_BASH_ENV` and is put back), turns POSIX mode and `inherit_errexit` off, and reads `/etc/profile` and the first of `~/.bash_profile`, `~/.bash_login` and `~/.profile` (in a shell that is not a login shell, `~/.bashrc`), at the top level, so what they declare is global. POSIX mode's history file is `~/.sh_history`, so the app exports `HISTFILE=~/.bash_history` when the environment has none, and the script unexports it again (`ELABRAVA_BASH_HISTFILE`). Ghostty's way, after Kitty's.
- **bash, rcfile way** (Apple's `/bin/bash` 3.2, which ignores `ENV` in POSIX mode, and a script path with `$`, a backtick or a backslash, which bash would expand in `ENV`): the shell starts as `bash --rcfile <script>`, not as a login shell, since a login shell ignores `--rcfile`. The script reads the same login files. The differences from a login shell: `shopt login_shell` is off, `$0` has no `-`, `logout` refuses and `~/.bash_logout` is not read.
- **bash, both ways:** while the person's files run, the server script's mark (`_elabrava_remote_loaded`) is set, so a copy of the [server script](remote-shell.md) that they source returns at once. Then the script reads the app's copy in its local mode (`_elabrava_remote_local=1`: the host is bash's `HOSTNAME`, never replaced, and no title), which adds its hook to `PROMPT_COMMAND` after the person's own. bash 4.4 and later marks commands from PS0. An older bash marks them from a DEBUG trap: the B mark notes the history number that the next line gets (`\!`), the trap writes C on the first command after a prompt, and the first piece of `PROMPT_COMMAND` clears the note, so an empty line writes nothing. HISTCMD is 1 inside a trap in bash 3.2, so C has the line only when the last history entry has that number. The trap keeps `$_`. No trap when the person has a DEBUG trap; a subshell alone on its line, `( … )`, runs no trap and gets no C or D.
- **fish:** the integration's folder goes first in `XDG_DATA_DIRS` (after it the person's value, else `/usr/local/share:/usr/share`), so fish reads `fish/vendor_conf.d/elabrava.fish` before the person's `conf.d` and `config.fish`. The script first puts `XDG_DATA_DIRS` back as it was (it waits in `ELABRAVA_FISH_DATA_DIRS`; empty means unset), also in a fish that is not interactive, so the programs it starts do not find the folder. fish 4.0 and later writes A, B, C with the command line, D and OSC 7 itself (its `mark-prompt` feature, on by default), so the script adds only `ssh`. An older fish, or one with `mark-prompt` off, gets A on `fish_prompt`, C on `fish_preexec`, D on `fish_postexec` and OSC 7 on each change of `PWD`, with no B.
- **A tab that runs a command** (`-c`): bash and fish get nothing; the command is not interactive.
- **Another shell** gets nothing; a shell that writes OSC 133 and OSC 7 itself gets the same features.

## ssh

Each shell's integration has an `ssh` function with [terminfo](terminfo.md)'s rules: `TERM=xterm-256color` for the host, or the entry installed there with `ssh_terminfo`. zsh has the install in zsh; bash and fish run `ssh-terminfo.sh` in the integration's folder with `/bin/sh` and ssh's arguments, which installs the entry when it should and exits 0 when the host has it. bash defines `ssh` only when the person's files did not (theirs wins; an alias named `ssh` still reaches it). fish reads the person's files after the integration, so a function of theirs replaces it. `ELABRAVA_SSH_TERMINFO` leaves the environment in all three.

## The tests every app must have

1. The environment: zsh gets `ZDOTDIR` and the person's in `ELABRAVA_ZSH_ZDOTDIR`; a bash other than `/bin/bash` gets `ENV`, `ELABRAVA_BASH_INJECT=posix`, `HISTFILE=$HOME/.bash_history` and `ELABRAVA_BASH_HISTFILE=1` and starts with `--posix` as a login shell; `/bin/bash` gets `rcfile` and starts with `--rcfile <script>` and no `-`; a person's `ENV` waits in `ELABRAVA_BASH_ENV` and their `HISTFILE` stays; a script path with `$` goes the rcfile way; fish gets the folder first in `XDG_DATA_DIRS` (`/usr/local/share:/usr/share` after it when there was none) and the old value in `ELABRAVA_FISH_DATA_DIRS`; a tab with a command and another shell (`/bin/sh`) get nothing.
2. bash 3.2 and a newer bash on a pseudo terminal with a synthetic home whose `.bash_profile` writes `profile`, sets `MINE=1` and a `PROMPT_COMMAND` that writes `pc`, and reads `.bashrc`, which writes `rc` and sets the prompt: the files ran as `profile`, `rc`, then `pc`; the first report is the home folder; `echo one; echo two` gives one command with the output `one\ntwo`; `echo "سلام" 'q'; false` gives that command line, the output `سلام q` and the exit status 1; `cd /tmp` reports `/tmp`; `MINE` is 1 and `ENV`, `ELABRAVA_BASH_INJECT` and `ELABRAVA_SSH_TERMINFO` are gone; the person's prompt shows; their `PROMPT_COMMAND` still runs at each prompt.
3. fish (skipped when it is not installed) with a `config.fish` that writes `config`, sets `MINE` and a prompt: the same, and `XDG_DATA_DIRS` and `ELABRAVA_FISH_DATA_DIRS` are gone.
4. With `enabled = false`, bash starts as before: its files run, its prompt shows, and no mark and no folder arrive (fish 4 writes its own).
5. ssh with a fake ssh in the path, in each bash and in fish: off, `ssh host` and `ssh -p 2222 host uname` run with `TERM=xterm-256color`; on, the first `ssh host` installs once and both `ssh host` get `xterm-elabrava`, `ssh host uname` and `ssh -N host` get `xterm-256color`, a host where the install fails on the host is tried once, `ssh -t host` with no entry gets `xterm-256color`, and `TERM` stays `xterm-elabrava` in the shell.

## Where it stands

macOS has it: `ShellIntegration.swift` (`environment`, `launch`), `Support/shell-integration/zsh`, `bash/elabrava.bash`, `fish/vendor_conf.d/elabrava.fish` and `ssh-terminfo.sh`, with tests 1 to 5 in `ShellIntegrationTests.swift` (zsh) and `BashFishIntegrationTests.swift` (bash and fish). The fish tests have not run yet: the Mac they were written on has no fish. Linux: not started.
