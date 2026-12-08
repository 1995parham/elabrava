# shellcheck shell=bash
# Elabrava's bash integration. Elabrava starts bash so that it reads this
# file instead of its own startup files, and this file reads them as bash
# would, then adds the hooks. Nothing in the person's files needs to change.
#
# Two ways in, as ShellIntegration.swift chooses (ELABRAVA_BASH_INJECT):
#
#   posix   `-bash --posix` with ENV naming this file. A bash in POSIX mode
#           reads only $ENV, so this file turns POSIX mode off and reads
#           /etc/profile and the first of ~/.bash_profile, ~/.bash_login and
#           ~/.profile, as a login bash does. The shell stays a login shell.
#           This is Ghostty's way (Kitty's before it).
#   rcfile  `bash --rcfile <this file>`, for Apple's /bin/bash 3.2, which
#           ignores ENV in POSIX mode. --rcfile works only in a shell that is
#           not a login shell, so this file reads the login files itself; the
#           shell is not a login shell (`shopt login_shell` is off, `logout`
#           refuses and ~/.bash_logout is not read).
#
# ENV names this file in both ways, and is put back (or unset) first, so a
# shell started inside does not read it. The hooks are the server script's
# (../remote/elabrava.sh), read in its local mode: OSC 133 A, B, C and D
# with the command line and the exit status, and OSC 7 with the folder. A
# bash before 4.4 has no PS0, so this file marks its commands from a DEBUG
# trap. An `ssh` function gives a host TERM=xterm-256color, or installs the
# terminfo entry there (../ssh-terminfo.sh), as the zsh integration does.

case $- in *i*) ;; *) builtin return 0 ;; esac

if [ -n "${ELABRAVA_BASH_INJECT-}" ]; then
    _elabrava_bash_inject=$ELABRAVA_BASH_INJECT
    _elabrava_bash_folder=${ENV%/*}
    builtin unset ENV ELABRAVA_BASH_INJECT
    if [ -n "${ELABRAVA_BASH_ENV+x}" ]; then
        builtin export ENV="$ELABRAVA_BASH_ENV"
        builtin unset ELABRAVA_BASH_ENV
    fi
    if [ "$_elabrava_bash_inject" = posix ]; then
        builtin set +o posix
        # POSIX mode turns it on, and turning POSIX mode off leaves it on.
        builtin shopt -u inherit_errexit 2>/dev/null
    fi
    # POSIX mode's history file is ~/.sh_history, so the app exports bash's
    # own, ~/.bash_history; it goes back to an unexported variable.
    if [ -n "${ELABRAVA_BASH_HISTFILE-}" ]; then
        builtin export -n HISTFILE
        builtin unset ELABRAVA_BASH_HISTFILE
    fi

    # A copy of the server script that the person's own files source finds
    # this mark and returns: the copy here, in its local mode, comes after.
    _elabrava_remote_loaded=1
    # The person's files at the top level, not in a function, so that what
    # they declare is global. See INVOCATION in bash(1).
    if [ "$_elabrava_bash_inject" = rcfile ] || builtin shopt -q login_shell; then
        if [ -r /etc/profile ]; then builtin source /etc/profile; fi
        for _elabrava_bash_file in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
            if [ -r "$_elabrava_bash_file" ]; then
                builtin source "$_elabrava_bash_file"
                builtin break
            fi
        done
    elif [ -r "$HOME/.bashrc" ]; then
        builtin source "$HOME/.bashrc"
    fi
    builtin unset _elabrava_bash_file _elabrava_bash_inject _elabrava_remote_loaded
else
    _elabrava_bash_folder=${BASH_SOURCE[0]%/*}
fi

_elabrava_remote_local=1
if [ -r "$_elabrava_bash_folder/../remote/elabrava.sh" ]; then
    builtin source "$_elabrava_bash_folder/../remote/elabrava.sh"
fi

# Before 4.4: C from the first command after a prompt, in a DEBUG trap.
# The B mark in PS1 notes the history number that the next line gets (\!),
# and the first piece of PROMPT_COMMAND (the server script's, which keeps
# $?) clears the note, so an empty line is no command. HISTCMD is 1 inside
# a trap in bash 3.2, so the line is the command's only when the last
# history entry has that number: a line kept out of the history leaves
# another entry there, and C goes without a line. `$_` is put back after
# the trap. Not when the person has a DEBUG trap of their own. A subshell
# alone on its line, `( … )`, runs no trap and gets no C or D.
if [ -n "${_elabrava_remote_b-}" ] && ((BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4))) &&
    [ -z "$(builtin trap -p DEBUG)" ]; then
    _elabrava_bash_waiting=
    # shellcheck disable=SC2016 # the prompt expands it.
    _elabrava_remote_b=$_elabrava_remote_b'${_elabrava_remote_none[_elabrava_bash_waiting=\!]-}'
    _elabrava_bash_debug() {
        [ -n "$_elabrava_bash_waiting" ] || builtin return 0
        builtin local number=$_elabrava_bash_waiting line
        _elabrava_bash_waiting=
        case $BASH_COMMAND in _elabrava_remote_status=*) builtin return 0 ;; esac
        _elabrava_remote_ran=1
        line=$(LC_ALL=C HISTTIMEFORMAT='' builtin history 1)
        # "   12  line", or "   12* line" for an entry edited since.
        line=${line#"${line%%[![:space:]]*}"}
        if [ "${line%%[!0-9]*}" = "$number" ]; then line=${line#*[[:digit:]][* ] }; else line=; fi
        _elabrava_remote_command "$line"
    }
    builtin trap '_elabrava_bash_last=$_; _elabrava_bash_debug; : "$_elabrava_bash_last"' DEBUG
fi

# ssh: a host does not know Elabrava's terminfo entry, xterm-elabrava, so
# ssh gives it TERM=xterm-256color, unless [shell_integration] ssh_terminfo
# (ELABRAVA_SSH_TERMINFO=1) asks to install the entry there. A function
# named ssh in the person's files wins; `function` keeps an alias named ssh
# from changing the name.
_elabrava_ssh_terminfo=${ELABRAVA_SSH_TERMINFO-}
builtin unset ELABRAVA_SSH_TERMINFO
_elabrava_ssh_helper=$_elabrava_bash_folder/../ssh-terminfo.sh
if ! builtin declare -F ssh >/dev/null; then
    function ssh {
        # Another TERM (a tmux pane, one the person set) goes on as it is.
        if [ "${TERM-}" != xterm-elabrava ]; then
            builtin command ssh "$@"
            builtin return
        fi
        builtin local term=xterm-256color
        if [ "$_elabrava_ssh_terminfo" = 1 ] && /bin/sh "$_elabrava_ssh_helper" "$@"; then term=xterm-elabrava; fi
        # env, not TERM=… before `command`: in bash 5.3 that left a ~ in a
        # later redirection as the home folder of the passwd entry.
        builtin command env TERM="$term" ssh "$@"
    }
fi
builtin unset _elabrava_bash_folder
