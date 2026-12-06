#!/usr/bin/env bash
# Report Claude Code's state to Elabrava with the program status protocol
# (OSC 7501): a mark on the tab's title, a notification when the tab is
# behind, the Dock badge, and a line in Window › Agents… (⌥⌘A), where Return
# goes to the agent's tmux pane. Other terminals ignore it.
#
#   SessionStart (not compact)        idle
#   UserPromptSubmit, PostToolUse     working
#   PermissionRequest                 blocked, kind=permission, and waits for
#                                     Allow, Always Allow or Deny on
#                                     Elabrava's notice
#   Notification elicitation_dialog   blocked, kind=question
#   Stop                              done, with the start of the last answer
#   StopFailure                       error, with the error as the message
#   SessionEnd                        clear (the subagents' records too)
#   SubagentStart                     working, id=sub/<type>-<end of agent id>
#   SubagentStop                      done, same id, with its last message
#
# A subagent's done record goes at the next prompt; a running one stays.
#
# Where Elabrava runs on this machine, the report goes through its control
# socket (`ctl status`), which names $TMUX_PANE: the record keeps its pane, so
# the agents view names the tmux window, goes to the pane, and keeps a
# finished agent listed. The hook also always writes the sequence to the tty
# of the claude process, for an Elabrava on another machine whose ssh tab
# shows this tmux session (hooks have no controlling terminal, and Claude
# Code's terminalSequence output accepts only OSC 0/1/2/9/99/777). An Elabrava
# that gets both keeps one record: the same pane and id. In tmux, Elabrava's
# OSC 7502 names the pane first, and both go in one DCS through tmux's
# passthrough (`set -g allow-passthrough all` in tmux.conf, so a pane that is
# not shown reaches the terminal too); Elabrava then
# lists the pane and selects it on the host over the tab's shared ssh
# connection.
#
# In tmux, the main record (never a subagent's) is also kept on the pane as
# user options, for the tmux status bar and Elabrava: @agent_state,
# @agent_kind (only while blocked), @agent_app, @agent_title, @agent_msg (one
# line, at most 200 characters) and @agent_since (Unix seconds when the state
# began; a report in the same state keeps it). A clear unsets them all.
#
# PermissionRequest asks instead of reporting (`ctl ask`): Elabrava writes
# the blocked report, and its notice, when the tab or pane is not in sight,
# has Allow and Deny. When Claude Code suggests allow rules for the request
# (permission_suggestions entries of type addRules with behavior allow),
# the notice also has Always Allow and names those rules; a click on it
# allows with exactly those entries as updatedPermissions, so Claude Code
# keeps the rules. Other suggestions (a mode, directories) never go on: the
# person sees rules, not a mode. The hook waits for the click (at most 25
# seconds, below the hook's own 40) and prints the decision as Claude
# Code's PermissionRequest output. For no decision (no notice went, the
# notice was clicked or dismissed, the time ran out, Claude Code went on)
# or any failure it prints nothing, and Claude Code shows its own prompt. The
# report also goes on the tty, as any other, 0.3 seconds after the ask
# started: an Elabrava here has the blocked record (and the notice with the
# buttons) by then, so the same report changes nothing, and an Elabrava on
# another computer whose ssh tab shows this tmux session gets it.
# Best-effort: nothing here fails the hook, and the hook prints nothing else
# (SessionStart's output would go to Claude's context).
input=$(cat)
field() { jq -r "${1} // empty" <<<"${input}"; }
# One line for people: control characters as spaces, at most 200 characters.
line() { jq -r "(${1} // \"\") | gsub(\"[[:cntrl:]]\"; \" \") | .[0:200]" <<<"${input}"; }

event=$(field .hook_event_name)

# PostToolUse runs after every tool: report working again only after a
# blocked state, which the session's state file remembers. The session's
# subagents are files in its .sub folder, named as their record and holding
# their state.
session=$(field .session_id)
state_dir="${TMPDIR:-/tmp}/claude-elabrava"
state_file="${state_dir}/${session:-none}"
sub_dir="${state_file}.sub"

# A subagent's record name: its type and the end of its id, in the bytes an
# id part may hold, at most 32 bytes.
sub_name() {
    local type id
    type=$(field .agent_type)
    type=$(printf '%s' "${type:-agent}" | LC_ALL=C tr -c 'A-Za-z0-9_.+-' '-' | head -c 23)
    id=$(field .agent_id)
    id=$(printf '%s' "${id}" | LC_ALL=C tr -cd 'A-Za-z0-9_.+-' | tail -c 8)
    printf '%s-%s' "${type}" "${id}"
}

msg=""
sub=""
always=""
case ${event} in
SessionStart)
    # compaction runs within a turn
    [[ $(field .source) == compact ]] && exit 0
    state=(state=idle)
    ;;
UserPromptSubmit) state=(state=working) ;;
PostToolUse)
    [[ -f ${state_file} ]] || exit 0
    state=(state=working)
    ;;
PermissionRequest)
    state=(state=blocked kind=permission)
    # What the person allows: the tool and its command, file or address.
    # shellcheck disable=SC2016 # $d is jq's
    msg=$(line '"Allow " + (.tool_name // "a tool") + ((.tool_input.command // .tool_input.file_path // .tool_input.url // .tool_input.pattern) as $d | if $d then ": " + ($d | tostring) else "" end) + "?"')
    # The allow rules Claude Code suggests, which Always Allow keeps, and
    # them for people: Tool(ruleContent), or Tool for the whole tool.
    allow_rules='[.permission_suggestions[]? | select(.type == "addRules" and .behavior == "allow" and (.rules | type == "array" and length > 0))]'
    always=$(line "${allow_rules} | [.[].rules[] | .toolName + (if (.ruleContent // \"\") != \"\" then \"(\" + .ruleContent + \")\" else \"\" end)] | join(\", \")")
    ;;
Notification)
    case $(field .notification_type) in
    elicitation_dialog) state=(state=blocked kind=question) ;;
    *) exit 0 ;;
    esac
    msg=$(line .message)
    ;;
Stop)
    state=(state=done)
    msg=$(line .last_assistant_message)
    ;;
StopFailure)
    state=(state=error)
    msg=$(line .error)
    ;;
SessionEnd) state=(state=clear) ;;
SubagentStart)
    sub=$(sub_name)
    state=(state=working)
    mkdir -p "${sub_dir}" && echo working >"${sub_dir}/${sub}"
    ;;
SubagentStop)
    # Claude Code's own internal agents stop without a start: no record.
    sub=$(sub_name)
    [[ -f ${sub_dir}/${sub} ]] || exit 0
    state=(state=done)
    msg=$(line .last_assistant_message)
    echo "done" >"${sub_dir}/${sub}"
    ;;
*) exit 0 ;;
esac

if [[ -z ${sub} ]]; then
    if [[ ${state[0]} == state=blocked ]]; then
        mkdir -p "${state_dir}" && : >"${state_file}"
    else
        rm -f "${state_file}"
    fi
    # the clear with no id takes the subagents' records too
    [[ ${state[0]} == state=clear ]] && rm -rf "${sub_dir}"
fi

# The tty of the first ancestor that has one (the claude process).
tty=""
pid=${PPID}
while [[ ${pid} -gt 1 ]]; do
    read -r t parent < <(ps -o tty=,ppid= -p "${pid}")
    # no terminal: "??" on macOS, "?" on Linux
    if [[ -n ${t} && ${t} != "?" && ${t} != "??" ]]; then
        tty="/dev/${t}"
        break
    fi
    pid=${parent:-1}
done
[[ -w ${tty} ]] || tty=""

ctl=${ELABRAVA_CTL:-/Applications/Elabrava.app/Contents/MacOS/Elabrava}

# Send one report, given as key=value words, through the control socket and
# as the sequence on the tty.
report() {
    [[ -x ${ctl} ]] && "${ctl}" ctl status "$@" >/dev/null 2>&1
    send_tty "$@"
}

# The report as the sequence (title and msg in base64) on the tty.
send_tty() {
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

# A new prompt takes away the records of the subagents that finished.
if [[ ${event} == UserPromptSubmit && -d ${sub_dir} ]]; then
    for f in "${sub_dir}"/*; do
        [[ -f ${f} && $(<"${f}") == "done" ]] || continue
        report state=clear "id=sub/${f##*/}"
        rm -f "${f}"
    done
fi

# The report's fields: the state, then a subagent's id, the app, the
# project's folder (or the subagent's type) as the title and the message
# (none for a clear).
if [[ -n ${sub} ]]; then
    title=$(line .agent_type)
else
    title=$(line '.cwd | split("/") | last')
fi
fields=("${state[@]}")
[[ -n ${sub} ]] && fields+=("id=sub/${sub}")
if [[ ${state[0]} != state=clear ]]; then
    fields+=(app=claude-code)
    [[ -n ${title} ]] && fields+=("title=${title}")
    [[ -n ${msg} ]] && fields+=("msg=${msg}")
fi

# The main record on the pane's options, in one tmux command.
keep_options() {
    [[ -n ${TMUX_PANE:-} && -z ${sub} ]] || return 0
    command -v tmux >/dev/null 2>&1 || return 0
    local args=() name new old kind
    if [[ ${state[0]} == state=clear ]]; then
        for name in state kind app title msg since; do opt "@agent_${name}"; done
    else
        new=${state[0]#state=}
        old=$(tmux show-options -p -t "${TMUX_PANE}" -qv @agent_state 2>/dev/null)
        kind=""
        [[ ${state[1]:-} == kind=* ]] && kind=${state[1]#kind=}
        opt @agent_state "${new}"
        opt @agent_kind "${kind}"
        opt @agent_app claude-code
        opt @agent_title "${title}"
        opt @agent_msg "${msg}"
        [[ ${old} == "${new}" ]] || opt @agent_since "$(date +%s)"
    fi
    tmux "${args[@]}" >/dev/null 2>&1
    return 0
}
# Set an option, or unset it with no value (in keep_options' args).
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

# A permission request waits for Allow or Deny on Elabrava's notice. Only
# the documented PermissionRequest output is printed, and only for a
# decision (https://code.claude.com/docs/en/hooks.md, PermissionRequest).
if [[ ${event} == PermissionRequest ]]; then
    keep_options
    decision=""
    ask_pid=""
    answer_file=$(mktemp "${TMPDIR:-/tmp}/elabrava-ask.XXXXXX" 2>/dev/null) || answer_file=""
    if [[ -x ${ctl} && -n ${answer_file} ]]; then
        "${ctl}" ctl ask "${fields[@]}" ${always:+"always=${always}"} timeout_ms=25000 >"${answer_file}" 2>/dev/null &
        ask_pid=$!
        sleep 0.3
    fi
    send_tty "${fields[@]}"
    if [[ -n ${ask_pid} ]] && wait "${ask_pid}"; then
        decision=$(jq -r '.result.decision // empty' <"${answer_file}" 2>/dev/null)
    fi
    [[ -n ${answer_file} ]] && rm -f "${answer_file}"
    case ${decision} in
    allow)
        printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'
        ;;
    always)
        # Only when the notice offered it: the suggested allow rules, as given.
        [[ -n ${always} ]] || exit 0
        out=$(jq -c "{hookSpecificOutput: {hookEventName: \"PermissionRequest\", decision: {behavior: \"allow\", updatedPermissions: ${allow_rules}}}}" <<<"${input}" 2>/dev/null)
        [[ -n ${out} ]] || exit 0
        printf '%s\n' "${out}"
        ;;
    deny)
        printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"The person denied this in an Elabrava notification."}}}'
        ;;
    *) exit 0 ;;
    esac
    # Decided: the agent goes on.
    rm -f "${state_file}"
    state=(state=working)
    msg=""
    fields=("${state[@]}" app=claude-code)
    [[ -n ${title} ]] && fields+=("title=${title}")
    report "${fields[@]}"
    keep_options
    exit 0
fi

report "${fields[@]}"
keep_options
exit 0
