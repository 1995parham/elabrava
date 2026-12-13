# shellcheck shell=bash
# Elabrava's shell integration for a shell on a server, for bash and zsh.
# Copy this file to the server and source it from ~/.bashrc or ~/.zshrc:
#
#     [ -r ~/.elabrava.sh ] && . ~/.elabrava.sh
#
# At each prompt the shell then tells the terminal where the prompt and the
# command start and end (OSC 133 A, B, C and D, with the exit status on D
# and the command line on C), its folder with the server's name (OSC 7) and
# a title of the server's name and the folder, or the program's name while
# one runs (OSC 2). Elabrava drops that title when ssh ends.
#
# Straight over ssh, Elabrava reads all of these. Behind tmux (on your Mac
# or on the server) tmux reads them for itself and passes on only the title
# and the folder of the pane in front, with `set-titles on` and the `osc7`
# terminal feature; see "Shell integration on a server" in Elabrava's
# README. elabrava_notify sends a desktop notification through tmux too,
# and elabrava_status a program status (OSC 7501) with its tmux pane.
#
# Set before the line that sources this file:
#     ELABRAVA_HOST=name   the name to report, instead of the host's own
#     ELABRAVA_TITLE=0     leave the title to the shell's prompt or theme
#     ELABRAVA_SSH_AGENT=0 never ask tmux for the ssh agent
#
# It needs nothing but the shell: no other program runs at a prompt, but
# tmux in a tmux pane whose ssh agent is gone (see _elabrava_remote_agent;
# ELABRAVA_SSH_AGENT=0 turns that off). bash
# 4.4 and later reports each command (PS0), with the line from its history
# (a command kept out of it goes without its line); an older bash reports
# only the prompt and the folder. Another shell, or a shell that is not
# interactive, reads the file and gets nothing. The approach follows
# Kitty's and Ghostty's bash and zsh integration (GPL-3.0, as Elabrava is).

# Interactive bash and zsh only, once.
case $- in *i*) ;; *) return 0 ;; esac
if [ -n "${_elabrava_remote_loaded-}" ]; then return 0; fi
if [ -n "${ZSH_VERSION-}" ]; then
    # A zsh that Elabrava started has its own integration already.
    if typeset -f _elabrava_precmd >/dev/null 2>&1; then return 0; fi
elif [ -z "${BASH_VERSION-}" ]; then
    return 0
fi
_elabrava_remote_loaded=1

# The name in the folder's report: Elabrava takes a folder whose host is
# empty, localhost or the Mac's own name for a folder of the Mac, so a
# server that calls itself localhost reports the address ssh reached, or,
# with no ssh in the environment (after `sudo -i`, in a container), a name
# that is never the Mac's.
#
# Elabrava's own bash integration on the Mac (bash/elabrava.bash) sources
# this file with _elabrava_remote_local=1: the name is then bash's own
# HOSTNAME, which is the Mac's, and no title is written.
_elabrava_remote_host=${ELABRAVA_HOST:-${HOST:-${HOSTNAME:-$(uname -n 2>/dev/null)}}}
if [ -n "${_elabrava_remote_local-}" ]; then _elabrava_remote_host=${HOSTNAME:-$(uname -n 2>/dev/null)}; fi
case ${_elabrava_remote_local:+local}$_elabrava_remote_host in
    '' | localhost | localhost.*)
        # SSH_CONNECTION is "client port server port".
        _elabrava_remote_address=${SSH_CONNECTION-}
        _elabrava_remote_address=${_elabrava_remote_address#* * }
        _elabrava_remote_address=${_elabrava_remote_address%% *}
        if [ -n "${SSH_CONNECTION-}" ]; then
            _elabrava_remote_host=$_elabrava_remote_address
        else
            _elabrava_remote_host=${_elabrava_remote_host:-localhost}.remote
        fi
        unset _elabrava_remote_address
        ;;
esac

# _elabrava_remote_encoded is $1 with every byte but [A-Za-z0-9/._~-]
# written as %XX, so a name with an escape or a BEL cannot end a sequence.
_elabrava_remote_encode() {
    _elabrava_remote_encoded=$1
    case $1 in *[!A-Za-z0-9/._~-]*) ;; *) return 0 ;; esac
    _elabrava_remote_encoded=
    if [ -n "${ZSH_VERSION-}" ]; then setopt localoptions no_multibyte; fi
    # Bytes, not characters: the length too is taken under LC_ALL=C.
    local LC_ALL=C
    local c i=0 n=${#1}
    while [ "$i" -lt "$n" ]; do
        c=${1:$i:1}
        case $c in
            [A-Za-z0-9/._~-]) _elabrava_remote_encoded=$_elabrava_remote_encoded$c ;;
            *)
                # bash 3.2 gives a byte from 0x80 up as a negative number.
                printf -v c '%d' "'$c"
                printf -v c '%%%02X' "$((c & 255))"
                _elabrava_remote_encoded=$_elabrava_remote_encoded$c
                ;;
        esac
        i=$((i + 1))
    done
}

# The folder (OSC 7) and the title (OSC 2) at a prompt.
_elabrava_remote_report() {
    _elabrava_remote_encode "$_elabrava_remote_host"
    local host=$_elabrava_remote_encoded
    _elabrava_remote_encode "$PWD"
    printf '\033]7;file://%s%s\007' "$host" "$_elabrava_remote_encoded"
    if [ "${ELABRAVA_TITLE-1}" != 0 ] && [ -z "${_elabrava_remote_local-}" ]; then
        local folder=$PWD
        case $folder in "$HOME" | "$HOME"/*) folder="~${folder#"$HOME"}" ;; esac
        _elabrava_remote_title "$_elabrava_remote_host:$folder"
    fi
}

# OSC 2 with no control characters, which would end it early.
_elabrava_remote_title() {
    if [ "${ELABRAVA_TITLE-1}" = 0 ] || [ -n "${_elabrava_remote_local-}" ]; then return 0; fi
    printf '\033]2;%s\007' "${1//[[:cntrl:]]/}"
}

# The command line on C, its first 1024 bytes; a bare C when it is not
# known. The title names only the program, not its arguments or the
# variables set before it, which can hold a secret.
_elabrava_remote_command() {
    local line=$1
    if [ -z "$line" ]; then
        printf '\033]133;C\007'
        return 0
    fi
    if [ "${#line}" -gt 1024 ]; then line=${line:0:1024}; fi
    _elabrava_remote_encode "$line"
    printf '\033]133;C;cmdline_url=%s\007' "$_elabrava_remote_encoded"
    line=${1#"${1%%[![:space:]]*}"}
    while case ${line%%[[:space:]]*} in *=*) true ;; *) false ;; esac; do
        case $line in *[[:space:]]*) ;; *) break ;; esac
        line=${line#*[[:space:]]}
        line=${line#"${line%%[![:space:]]*}"}
    done
    line=${line%%[[:space:]]*}
    case $line in *=*) line= ;; esac
    _elabrava_remote_title "$_elabrava_remote_host: $line"
}

# [tmux] ssh_agent: in a tmux pane whose agent is gone (the ssh connection
# that forwarded it ended, or a client with no agent attached), take the
# session's agent, else the server's, when that one is a socket. Elabrava's
# ssh tabs give the session a link that each connection points again. tmux
# runs only when SSH_AUTH_SOCK is not a socket, and when it is unset only at
# the first prompt. ELABRAVA_SSH_AGENT=0 turns it off.
_elabrava_remote_agent() {
    if [ -z "${TMUX-}" ] || [ "${ELABRAVA_SSH_AGENT-}" = 0 ] || [ -S "${SSH_AUTH_SOCK-}" ]; then return 0; fi
    if [ -z "${SSH_AUTH_SOCK-}" ] && [ -n "${_elabrava_remote_agent_tried-}" ]; then return 0; fi
    _elabrava_remote_agent_tried=1
    if _elabrava_remote_agent_from || _elabrava_remote_agent_from -g; then
        SSH_AUTH_SOCK=$_elabrava_remote_agent_path
        export SSH_AUTH_SOCK
    fi
}

# 0 when tmux's SSH_AUTH_SOCK (show-environment with "$@") is a socket,
# which is then _elabrava_remote_agent_path.
_elabrava_remote_agent_from() {
    _elabrava_remote_agent_path=$(command tmux show-environment "$@" SSH_AUTH_SOCK 2>/dev/null) || return 1
    _elabrava_remote_agent_path=${_elabrava_remote_agent_path#SSH_AUTH_SOCK=}
    case $_elabrava_remote_agent_path in /*) [ -S "$_elabrava_remote_agent_path" ] ;; *) return 1 ;; esac
}

# 0 behind tmux, where a sequence that tmux keeps for itself has to go in
# its passthrough.
_elabrava_remote_tmux() {
    [ -n "${TMUX-}" ] || case ${TERM-} in tmux* | screen*) true ;; *) false ;; esac
}

# elabrava_notify TITLE [BODY]: a desktop notification (OSC 777). Behind tmux
# it goes in tmux's passthrough (`allow-passthrough on`, in a pane that
# shows), since tmux keeps OSC 777 for itself.
elabrava_notify() {
    local title=${1-} body=${2-}
    title=${title//[[:cntrl:];]/}
    body=${body//[[:cntrl:]]/}
    if _elabrava_remote_tmux; then
        # shellcheck disable=SC1003 # the backslash ends the DCS (ST).
        printf '\033Ptmux;\033\033]777;notify;%s;%s\007\033\\' "$title" "$body"
    else
        printf '\033]777;notify;%s;%s\007' "$title" "$body"
    fi
}

# _elabrava_remote_encoded is $1 in base64, and _elabrava_remote_bytes its
# length in bytes, with no program but the shell.
_elabrava_remote_base64() {
    _elabrava_remote_encoded=
    if [ -n "${ZSH_VERSION-}" ]; then setopt localoptions no_multibyte; fi
    local LC_ALL=C
    local digits=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/
    local c group k i=0 n=${#1}
    _elabrava_remote_bytes=$n
    while [ "$i" -lt "$n" ]; do
        # Three bytes (zeros past the end) make four digits of six bits.
        group=0 k=0
        while [ "$k" -lt 3 ]; do
            c=0
            if [ "$((i + k))" -lt "$n" ]; then printf -v c '%d' "'${1:$((i + k)):1}"; fi
            group=$(((group << 8) | (c & 255)))
            k=$((k + 1))
        done
        _elabrava_remote_encoded=$_elabrava_remote_encoded${digits:$((group >> 18 & 63)):1}${digits:$((group >> 12 & 63)):1}
        case $((n - i)) in
            1) _elabrava_remote_encoded="$_elabrava_remote_encoded==" ;;
            2) _elabrava_remote_encoded=$_elabrava_remote_encoded${digits:$((group >> 6 & 63)):1}= ;;
            *) _elabrava_remote_encoded=$_elabrava_remote_encoded${digits:$((group >> 6 & 63)):1}${digits:$((group & 63)):1} ;;
        esac
        i=$((i + 3))
    done
}

# 0 when $1 is a name of program status (an app, a part of an id): 1 to 32
# bytes of [A-Za-z0-9_.+-].
_elabrava_remote_name() {
    local LC_ALL=C
    case $1 in '' | *[!A-Za-z0-9_.+-]*) return 1 ;; esac
    [ "${#1}" -le 32 ]
}

# 0 when $1 is a record's id: empty, or up to 8 names joined by single
# slashes, at most 128 bytes.
_elabrava_remote_id() {
    local rest=$1 depth=0
    if [ -z "$rest" ]; then return 0; fi
    if [ "${#rest}" -gt 128 ]; then return 1; fi
    while :; do
        depth=$((depth + 1))
        if [ "$depth" -gt 8 ] || ! _elabrava_remote_name "${rest%%/*}"; then return 1; fi
        case $rest in */*) rest=${rest#*/} ;; *) return 0 ;; esac
    done
}

# Why elabrava_status refuses, on standard error, without control characters.
_elabrava_remote_refuse() {
    printf 'elabrava_status: %s\n' "${1//[[:cntrl:]]/}" >&2
}

# elabrava_status STATE [key=value ...]: a program status report (OSC 7501).
# STATE is idle, working, done, blocked, error or clear; the keys are kind,
# progress, id, app, title and msg, with title and msg as plain text, which
# goes in base64 with each control character as a space. With TMUX_PANE set,
# an OSC 7502 before it names the pane. Behind tmux both go in one
# passthrough. Anything else is refused with status 2.
elabrava_status() {
    if [ "$#" -eq 0 ]; then
        _elabrava_remote_refuse 'usage: elabrava_status STATE [kind=|progress=|id=|app=|title=|msg=VALUE ...]'
        return 2
    fi
    local state=$1 pair key value kind='' progress='' id='' app='' title='' msg='' body escape=$'\033' bell=$'\007' sequence=''
    case $state in
        idle | working | done | blocked | error | clear) ;;
        *)
            _elabrava_remote_refuse "unknown state '$state' (idle, working, done, blocked, error or clear)"
            return 2
            ;;
    esac
    shift
    for pair in "$@"; do
        key=${pair%%=*} value=${pair#*=}
        case $pair in *=*) ;; *) key= ;; esac
        case $key in
            kind) case $value in permission | question | auth) kind=$value ;; *) key= ;; esac ;;
            progress) case $value in [0-9] | [1-9][0-9] | 100) progress=$value ;; *) key= ;; esac ;;
            id) if _elabrava_remote_id "$value"; then id=$value; else key=; fi ;;
            app) if _elabrava_remote_name "$value"; then app=$value; else key=; fi ;;
            title) title=${value//[[:cntrl:]]/ } ;;
            msg) msg=${value//[[:cntrl:]]/ } ;;
            *)
                _elabrava_remote_refuse "unknown key in '$pair' (kind, progress, id, app, title or msg)"
                return 2
                ;;
        esac
        if [ -z "$key" ]; then
            _elabrava_remote_refuse "bad value in '$pair'"
            return 2
        fi
    done
    body=state=$state${kind:+:kind=$kind}${progress:+:progress=$progress}${id:+:id=$id}${app:+:app=$app}
    if [ -n "$title" ]; then
        _elabrava_remote_base64 "$title"
        if [ "$_elabrava_remote_bytes" -gt 192 ]; then
            _elabrava_remote_refuse 'the title is longer than 192 bytes'
            return 2
        fi
        body=${body}:title=$_elabrava_remote_encoded
    fi
    if [ -n "$msg" ]; then
        _elabrava_remote_base64 "$msg"
        if [ "$_elabrava_remote_bytes" -gt 2048 ]; then
            _elabrava_remote_refuse 'the message is longer than 2048 bytes'
            return 2
        fi
        body=${body}:msg=$_elabrava_remote_encoded
    fi
    # tmux's pane id: % and 1 to 9 digits.
    case ${TMUX_PANE-} in %[0-9]*)
        case ${TMUX_PANE#%} in *[!0-9]* | ??????????*) ;; *) sequence=$escape]7502\;pane=$TMUX_PANE$bell ;; esac
        ;;
    esac
    sequence=$sequence$escape]7501\;$body$bell
    if _elabrava_remote_tmux; then
        # shellcheck disable=SC1003 # the backslash ends the DCS (ST).
        printf '\033Ptmux;%s\033\\' "${sequence//$escape/$escape$escape}"
    else
        printf '%s' "$sequence"
    fi
}

if [ -n "${ZSH_VERSION-}" ]; then
    # 1 while a command runs: C is written and D is not yet.
    _elabrava_remote_running=0

    _elabrava_remote_precmd() {
        local exit_status=$?
        emulate -L zsh
        if ((_elabrava_remote_running)); then
            printf '\033]133;D;%s\007' "$exit_status"
            _elabrava_remote_running=0
        fi
        _elabrava_remote_report
        _elabrava_remote_agent
        # The marks go in the prompt, so zsh writes them again each time it
        # draws it; a theme that sets PS1 again gets them again. This hook
        # moves itself last, after a theme's own.
        if [[ ${precmd_functions[-1]} != _elabrava_remote_precmd ]]; then
            # shellcheck disable=SC2206 # zsh: the names, without this one.
            precmd_functions=(${precmd_functions:#_elabrava_remote_precmd} _elabrava_remote_precmd)
        fi
        local mark_a=$'%{\e]133;A\a%}' mark_b=$'%{\e]133;B\a%}' mark_s=$'%{\e]133;P;k=s\a%}'
        if [[ -o prompt_percent && $PS1 != $mark_a* ]]; then
            # A prompt that ends in a lone % would join the { of the mark.
            [[ $PS1 == *[^%]% || $PS1 == % ]] && PS1=$PS1%
            PS1=$mark_a${PS1//$'\n'/$'\n'$mark_s}$mark_b
            [[ $PS2 == *[^%]% || $PS2 == % ]] && PS2=$PS2%
            [[ $PS2 == $mark_s* ]] || PS2=$mark_s$PS2$mark_b
        fi
    }

    _elabrava_remote_preexec() {
        emulate -L zsh
        _elabrava_remote_command "$1"
        _elabrava_remote_running=1
    }

    typeset -ag precmd_functions preexec_functions
    precmd_functions+=(_elabrava_remote_precmd)
    preexec_functions+=(_elabrava_remote_preexec)
else
    _elabrava_remote_a='\[\e]133;A\a\]'
    _elabrava_remote_b='\[\e]133;B\a\]'
    _elabrava_remote_s='\[\e]133;P;k=s\a\]'
    # PS0 sets it to 1 when a command runs; the next prompt writes D.
    _elabrava_remote_ran=

    _elabrava_remote_prompt() {
        local exit_status=${_elabrava_remote_status:-$?}
        unset _elabrava_remote_status
        if [ -n "$_elabrava_remote_ran" ]; then
            printf '\033]133;D;%s\007' "$exit_status"
            _elabrava_remote_ran=
        fi
        _elabrava_remote_report
        _elabrava_remote_agent
        _elabrava_remote_history=${HISTCMD-}
        # The marks go in the prompt (readline draws it again on a resize).
        # This hook runs after the person's PROMPT_COMMAND, so a prompt
        # that they set again at each prompt gets them again.
        case $PS1 in "$_elabrava_remote_a"*) ;; *)
            PS1=$_elabrava_remote_a${PS1//\\n/\\n$_elabrava_remote_s}$_elabrava_remote_b ;;
        esac
        case $PS2 in "$_elabrava_remote_s"*) ;; *) PS2=$_elabrava_remote_s$PS2$_elabrava_remote_b ;; esac
        return "$exit_status"
    }

    # PS0 runs before each command. The array's subscript sets
    # _elabrava_remote_ran in this shell and expands to nothing; the
    # command substitution reads the line from the history in a subshell.
    # A command that did not go into the history (HISTCONTROL, `set +o
    # history`) leaves HISTCMD as it was at the prompt; the last entry is
    # then another command, so C goes without the line.
    _elabrava_remote_preexec() {
        local line=
        if [ "${HISTCMD-}" != "${_elabrava_remote_history-}" ]; then
            line=$(LC_ALL=C HISTTIMEFORMAT='' builtin history 1)
            line=${line#*[[:digit:]][* ] }
        fi
        _elabrava_remote_command "$line"
    }

    _elabrava_remote_return() { return "$1"; }

    if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4))); then
        # shellcheck disable=SC2016 # PS0 expands it before each command.
        PS0=${PS0-}'${_elabrava_remote_none[_elabrava_remote_ran=1]-}$(_elabrava_remote_preexec)'
    fi
    if ((BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1))); then
        # Each entry of the array gets the command's exit status.
        PROMPT_COMMAND+=(_elabrava_remote_prompt)
    else
        # The status is kept before the person's commands run, and given
        # back to them.
        _elabrava_remote_line=${PROMPT_COMMAND-}
        while case $_elabrava_remote_line in *[\;[:space:]]) true ;; *) false ;; esac; do
            _elabrava_remote_line=${_elabrava_remote_line%?}
        done
        # shellcheck disable=SC2178 # before bash 5.1 it is a string.
        PROMPT_COMMAND='_elabrava_remote_status=$?;_elabrava_remote_return "$_elabrava_remote_status";'${_elabrava_remote_line:+"$_elabrava_remote_line;"}_elabrava_remote_prompt
        unset _elabrava_remote_line
    fi
fi
