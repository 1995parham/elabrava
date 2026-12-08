# shellcheck shell=sh
# Elabrava's terminfo install for ssh, for the bash and fish integration:
# their `ssh` function runs `/bin/sh ssh-terminfo.sh ARGS...` with ssh's own
# arguments when [shell_integration] ssh_terminfo is on and TERM is
# xterm-elabrava. It is the zsh integration's _elabrava_ssh_install in plain
# sh, and keeps its rules:
#
# Exit 0 when the host that the arguments name has the entry, so ssh may send
# TERM=xterm-elabrava; else 1, and ssh sends xterm-256color. The entry is
# installed once per user, host and port, in the host's ~/.terminfo, and the
# answer is kept in ssh-terminfo in the state folder. Nothing is sent when
# ssh would open no terminal there (a command, -N, -W, -G, -T, RequestTTY no,
# a RemoteCommand), since only a terminal uses TERM. With -t, 0 only when the
# host already has the entry: the install then would get a terminal, where
# tic never sees the end of its input.

[ -t 0 ] && [ -t 1 ] || exit 1

# ssh's options that take a value, and those that open no session, as
# OpenSSH's getopt string has them.
with_value=BbcDEeFIiJLlmOoPpQRSWw
no_session=GNOQTVWf
skip=0 destination=0 ends=0 tty=0
for arg in "$@"; do
    if [ "$skip" = 1 ]; then
        skip=0
    elif [ "$ends" = 1 ] || case $arg in -?*) false ;; *) true ;; esac; then
        # The destination, then a command: a terminal only with -t.
        if [ "$destination" = 1 ]; then
            [ "$tty" = 1 ] || exit 1
            break
        fi
        destination=1
    elif [ "$arg" = -- ]; then
        ends=1
    else
        rest=${arg#-}
        while [ -n "$rest" ]; do
            letter=${rest%"${rest#?}"}
            rest=${rest#?}
            case $no_session in *"$letter"*) exit 1 ;; esac
            [ "$letter" = t ] && tty=1
            case $with_value in *"$letter"*)
                [ -z "$rest" ] && skip=1
                break
                ;;
            esac
        done
    fi
done
[ "$destination" = 1 ] || exit 1

user='' host='' port=22 sessiontype=default requesttty=auto stdinnull='' fork='' remote=0
while IFS= read -r line; do
    value=${line#* }
    case $line in
        'user '*) user=$value ;;
        'hostname '*) host=$value ;;
        'port '*) port=${value:-22} ;;
        'sessiontype '*) sessiontype=$value ;;
        'requesttty '*) requesttty=$value ;;
        'stdinnull '*) stdinnull=$value ;;
        'forkafterauthentication '*) fork=$value ;;
        'remotecommand '*) remote=1 ;;
    esac
done <<EOF
$(ssh -G "$@" 2>/dev/null)
EOF
[ -n "$user" ] && [ -n "$host" ] || exit 1
[ "$sessiontype" = default ] || exit 1
case $requesttty in no | false) exit 1 ;; esac
[ "$stdinnull" != yes ] && [ "$fork" != yes ] && [ "$remote" = 0 ] || exit 1

key=$user@$host:$port
state=${ELABRAVA_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/elabrava}
cache=$state/ssh-terminfo
# A line "key" for a host that has the entry, "key no" for one where tic
# failed: neither is tried again.
if [ -r "$cache" ]; then
    grep -Fqx -e "$key" "$cache" && exit 0
    grep -Fqx -e "$key no" "$cache" && exit 1
fi
[ "$tty" = 0 ] || exit 1

# A connection of its own, closed after it (ControlPersist=no), with no
# forwardings and no terminal (-T, so tic sees the end of its input).
# infocmp's first line, a comment, names the folder here: left out. The
# pipeline's status is ssh's.
control=${TMPDIR:-/tmp}
control=${control%/}/elabrava-ssh-$$
infocmp -0 -x xterm-elabrava 2>/dev/null | grep -v '^#' |
    ssh -o ControlMaster=yes -o ControlPersist=no -o "ControlPath=$control" -o ClearAllForwardings=yes -T "$@" \
        "sh -c 'tic -x -o ~/.terminfo - 2>/dev/null && infocmp -x xterm-elabrava >/dev/null 2>&1'" >/dev/null
result=$?
# The state folder is the user's only (0700), as the app makes it, and so
# is each folder above it that mkdir makes.
if [ "$result" = 0 ]; then
    (umask 077 && mkdir -p -- "$state") 2>/dev/null && printf '%s\n' "$key" >>"$cache"
    exit 0
fi
# 255 is ssh's own failure (no connection, no login), above 128 a signal (^C
# at the password prompt): the next connection tries again. Anything else
# came from the host.
if [ "$result" = 255 ] || [ "$result" -gt 128 ]; then
    printf '%s\n' "elabrava: xterm-elabrava not installed on $key this time; it gets TERM=xterm-256color" >&2
else
    (umask 077 && mkdir -p -- "$state") 2>/dev/null && printf '%s\n' "$key no" >>"$cache"
    printf '%s\n' "elabrava: could not install xterm-elabrava on $key (no tic there?); it gets TERM=xterm-256color from now on (remove its line in $cache to try again)" >&2
fi
exit 1
