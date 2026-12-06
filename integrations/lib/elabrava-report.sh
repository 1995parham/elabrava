# shellcheck shell=bash
# Elabrava's program status reports (OSC 7501) for a coding agent's hook,
# shared by the hooks of Codex, Gemini CLI and GitHub Copilot CLI in
# integrations/. Source it; it prints nothing.
#
# The Claude Code plugin keeps its own copy of this logic in
# integrations/claude-code/scripts/elabrava-status.sh: Claude Code installs a
# plugin by copying its folder, so the plugin cannot read this file. A change
# to how a report is sent goes into both.
#
# The caller sets three variables, then calls elabrava_report:
#   elabrava_app      the report's app (letters, digits and _.+-, at most 32 bytes)
#   elabrava_input    the event's JSON, for elabrava_field and elabrava_line
#   elabrava_session  the agent's session id, which names the state file
#
# elabrava_report <state> [kind] [title] [msg] sends one report of the main
# record. Where Elabrava runs on this machine it goes through the control
# socket (`ctl status`), which names $TMUX_PANE. It is also always written to
# the tty of the first ancestor that has one (the agent), for an Elabrava on
# another machine whose ssh tab shows this tmux session: in tmux, OSC 7502
# names the pane and both go in one DCS through tmux's passthrough
# (`set -g allow-passthrough all`). In tmux the record is also kept on the
# pane as the user options @agent_state, @agent_kind, @agent_app,
# @agent_title, @agent_msg and @agent_since. The rules are in
# docs/specs/program-status.md and docs/specs/remote-program-status.md.
#
# The state file remembers a blocked state, so that a hook after each tool
# reports working again only after one (elabrava_was_blocked).

# A field of the event, empty when missing.
elabrava_field() { jq -r "${1} // empty" <<<"${elabrava_input:-}" 2>/dev/null; }

# One line for people: control characters as spaces, at most 200 characters.
elabrava_line() {
    jq -r "(${1} // \"\") | tostring | gsub(\"[[:cntrl:]]\"; \" \") | .[0:200]" <<<"${elabrava_input:-}" 2>/dev/null
}

# The state file of the session, in the bytes a file name may safely hold.
elabrava_state_file() {
    local session
    session=$(printf '%s' "${elabrava_session:-none}" | LC_ALL=C tr -c 'A-Za-z0-9_.+-' '-' | head -c 64)
    printf '%s/%s-elabrava/%s' "${TMPDIR:-/tmp}" "${elabrava_app:-agent}" "${session:-none}"
}

elabrava_was_blocked() { [[ -f $(elabrava_state_file) ]]; }

# The tty of the first ancestor that has one: hooks have no controlling terminal.
_elabrava_tty() {
    local pid=${PPID} t parent
    while [[ ${pid} -gt 1 ]]; do
        read -r t parent < <(ps -o tty=,ppid= -p "${pid}")
        # no terminal: "??" on macOS, "?" on Linux
        if [[ -n ${t} && ${t} != "?" && ${t} != "??" ]]; then
            [[ -w /dev/${t} ]] && printf '/dev/%s' "${t}"
            return 0
        fi
        pid=${parent:-1}
    done
    return 0
}

# Send one report, given as key=value words, through the control socket and
# as the sequence (title and msg in base64) on the tty.
_elabrava_send() {
    local ctl=${ELABRAVA_CTL:-/Applications/Elabrava.app/Contents/MacOS/Elabrava}
    [[ -x ${ctl} ]] && "${ctl}" ctl status "$@" >/dev/null 2>&1
    local tty
    tty=$(_elabrava_tty)
    [[ -n ${tty} ]] || return 0
    local body="" f
    for f in "$@"; do
        case ${f} in
        title=* | msg=*) f="${f%%=*}=$(printf '%s' "${f#*=}" | base64 | tr -d '\n')" ;;
        esac
        body+="${body:+:}${f}"
    done
    if [[ -n ${TMUX_PANE:-} ]]; then
        # OSC 7502 names the pane of the report after it; the DCS ends with ST (ESC \)
        printf '\ePtmux;\e\e]7502;pane=%s\a\e\e]7501;%s\a%s' "${TMUX_PANE}" "${body}" $'\e\\' >"${tty}" 2>/dev/null
    else
        printf '\e]7501;%s\a' "${body}" >"${tty}" 2>/dev/null
    fi
    return 0
}

# The main record on the pane's options, in one tmux command.
_elabrava_pane_options() {
    local state=$1 kind=$2 title=$3 msg=$4
    [[ -n ${TMUX_PANE:-} ]] || return 0
    command -v tmux >/dev/null 2>&1 || return 0
    local args=() name old
    # Set an option, or unset it with no value.
    opt() {
        local value=${2-}
        # tmux takes an argument's last ";" as the end of the command; "\;" is a ";"
        [[ ${value} == *";" ]] && value="${value%;}\\;"
        if [[ -n ${value} ]]; then
            args+=(set-option -p -t "${TMUX_PANE}" "${1}" "${value}" \;)
        else
            args+=(set-option -p -u -t "${TMUX_PANE}" "${1}" \;)
        fi
    }
    if [[ ${state} == clear ]]; then
        for name in state kind app title msg since; do opt "@agent_${name}"; done
    else
        old=$(tmux show-options -p -t "${TMUX_PANE}" -qv @agent_state 2>/dev/null)
        opt @agent_state "${state}"
        opt @agent_kind "${kind}"
        opt @agent_app "${elabrava_app:-agent}"
        opt @agent_title "${title}"
        opt @agent_msg "${msg}"
        [[ ${old} == "${state}" ]] || opt @agent_since "$(date +%s)"
    fi
    unset -f opt
    tmux "${args[@]}" >/dev/null 2>&1
    return 0
}

# Report the main record: the state, the kind (blocked only), the title and
# the message (none for a clear).
elabrava_report() {
    local state=$1 kind=${2-} title=${3-} msg=${4-} file
    file=$(elabrava_state_file)
    if [[ ${state} == blocked ]]; then
        mkdir -p "${file%/*}" && : >"${file}"
    else
        rm -f "${file}"
    fi
    local fields=("state=${state}")
    [[ -n ${kind} ]] && fields+=("kind=${kind}")
    if [[ ${state} != clear ]]; then
        fields+=("app=${elabrava_app:-agent}")
        [[ -n ${title} ]] && fields+=("title=${title}")
        [[ -n ${msg} ]] && fields+=("msg=${msg}")
    fi
    _elabrava_send "${fields[@]}"
    _elabrava_pane_options "${state}" "${kind}" "${title}" "${msg}"
    return 0
}
