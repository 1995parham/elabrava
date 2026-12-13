# Elabrava's fish integration. Elabrava starts fish with the folder above
# fish/ (the app's shell-integration) first in XDG_DATA_DIRS, so fish reads
# this file from vendor_conf.d before the person's own conf.d and
# config.fish, which then run as in any other terminal.
#
# fish 4.0 and later marks the prompt and each command itself (OSC 133 A, B,
# C with the command line, D with the exit status) and reports its folder
# (OSC 7), so here this file only adds the `ssh` function and the ssh
# agent's prompt hook. An older fish
# gets the marks and the folder from this file: A at each prompt, C and D
# around each command, OSC 7 at the first prompt and on each change of the
# folder. It has no B, so Run Again does not know that the shell waits.
#
# XDG_DATA_DIRS goes back to what it was first, also in a fish that is not
# interactive, so the programs it starts do not find this folder.

if set -q ELABRAVA_FISH_DATA_DIRS
    if test -n "$ELABRAVA_FISH_DATA_DIRS"
        set --global --export XDG_DATA_DIRS $ELABRAVA_FISH_DATA_DIRS
    else
        set --erase XDG_DATA_DIRS
    end
    set --erase ELABRAVA_FISH_DATA_DIRS
end

status is-interactive; or exit 0

# The app's shell-integration folder: this file is fish/vendor_conf.d in it.
set --global _elabrava_folder (string replace --regex -- '/fish/vendor_conf\.d/[^/]*$' '' (status current-filename))

if not status test-feature mark-prompt 2>/dev/null
    function _elabrava_report_folder --on-variable PWD
        status is-command-substitution; and return
        printf '\e]7;file://%s%s\a' (string escape --style=url -- $hostname) (string escape --style=url -- $PWD)
    end

    function _elabrava_prompt_start --on-event fish_prompt
        printf '\e]133;A\a'
    end

    function _elabrava_command_start --on-event fish_preexec
        # $argv[1] is the command line as typed; the start of a long one is enough.
        printf '\e]133;C;cmdline_url=%s\a' (string escape --style=url -- (string sub --length 1024 -- $argv[1]))
    end

    function _elabrava_command_end --on-event fish_postexec
        printf '\e]133;D;%s\a' $status
    end

    _elabrava_report_folder
end

# [tmux] ssh_agent: in a tmux pane whose agent is gone (a client with no
# agent attached, or the ssh connection that forwarded it ended), take the
# session's agent, else the server's, when that one is a socket. tmux runs
# only when SSH_AUTH_SOCK is not a socket, and when it is unset only at the
# first prompt. ELABRAVA_SSH_AGENT=0 turns it off.
function _elabrava_ssh_agent --on-event fish_prompt
    set -q TMUX; or return
    test "$ELABRAVA_SSH_AGENT" = 0; and return
    test -S "$SSH_AUTH_SOCK"; and return
    test -z "$SSH_AUTH_SOCK"; and set -q _elabrava_agent_tried; and return
    set --global _elabrava_agent_tried 1
    for scope in session global
        set --local line
        if test $scope = session
            set line (command tmux show-environment SSH_AUTH_SOCK 2>/dev/null)
        else
            set line (command tmux show-environment -g SSH_AUTH_SOCK 2>/dev/null)
        end
        set line (string replace --regex -- '^SSH_AUTH_SOCK=' '' $line)
        if string match --quiet -- '/*' "$line"; and test -S "$line"
            set --global --export SSH_AUTH_SOCK $line
            return
        end
    end
end

# ssh: a host does not know Elabrava's terminfo entry, xterm-elabrava, so
# ssh gives it TERM=xterm-256color, unless [shell_integration] ssh_terminfo
# (ELABRAVA_SSH_TERMINFO=1) asks to install the entry there (the zsh
# integration's rules, in ../../ssh-terminfo.sh). A function named ssh in
# the person's own files, read after this one, wins.
set --global _elabrava_ssh_terminfo 0
test "$ELABRAVA_SSH_TERMINFO" = 1; and set _elabrava_ssh_terminfo 1
set --erase ELABRAVA_SSH_TERMINFO

function ssh --wraps ssh --description 'ssh with the TERM a host knows'
    # Another TERM (a tmux pane, one the person set) goes on as it is.
    if test "$TERM" != xterm-elabrava
        command ssh $argv
        return
    end
    set --local term xterm-256color
    if test $_elabrava_ssh_terminfo = 1; and /bin/sh $_elabrava_folder/ssh-terminfo.sh $argv
        set term xterm-elabrava
    end
    env TERM=$term ssh $argv
end
