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
# README. elabrava_notify sends a desktop notification through tmux too.
#
# Set before the line that sources this file:
#     ELABRAVA_HOST=name   the name to report, instead of the host's own
#     ELABRAVA_TITLE=0     leave the title to the shell's prompt or theme
#
# It needs nothing but the shell: no other program runs at a prompt. bash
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
_elabrava_remote_host=${ELABRAVA_HOST:-${HOST:-${HOSTNAME:-$(uname -n 2>/dev/null)}}}
case $_elabrava_remote_host in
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
    if [ "${ELABRAVA_TITLE-1}" != 0 ]; then
        local folder=$PWD
        case $folder in "$HOME" | "$HOME"/*) folder="~${folder#"$HOME"}" ;; esac
        _elabrava_remote_title "$_elabrava_remote_host:$folder"
    fi
}

# OSC 2 with no control characters, which would end it early.
_elabrava_remote_title() {
    if [ "${ELABRAVA_TITLE-1}" = 0 ]; then return 0; fi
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

# elabrava_notify TITLE [BODY]: a desktop notification (OSC 777). Behind tmux
# it goes in tmux's passthrough (`allow-passthrough on`, in a pane that
# shows), since tmux keeps OSC 777 for itself.
elabrava_notify() {
    local title=${1-} body=${2-}
    title=${title//[[:cntrl:];]/}
    body=${body//[[:cntrl:]]/}
    if [ -n "${TMUX-}" ] || case ${TERM-} in tmux* | screen*) true ;; *) false ;; esac; then
        # shellcheck disable=SC1003 # the backslash ends the DCS (ST).
        printf '\033Ptmux;\033\033]777;notify;%s;%s\007\033\\' "$title" "$body"
    else
        printf '\033]777;notify;%s;%s\007' "$title" "$body"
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
