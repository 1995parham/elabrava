#!/usr/bin/env bash
# Report OpenAI Codex's state to Elabrava with the program status protocol
# (OSC 7501), from Codex's hooks (https://developers.openai.com/codex/hooks):
#
#   SessionStart (not compact)              idle
#   UserPromptSubmit                        working
#   PostToolUse after a blocked state       working
#   PermissionRequest                       blocked, kind=permission
#   Stop                                    done
#   PostModelRequest with status=failed     error, with the error (main agent only)
#   Interrupt                               idle (the person stopped the turn)
#   SessionEnd                              clear
#
# Codex has no hook for a question to the person, so blocked with
# kind=question never comes. SubagentStart and SubagentStop are not mapped
# yet: no subagent gets a record of its own.
#
# With no hooks, Codex's `notify` program in config.toml gets one JSON
# argument, only for `agent-turn-complete`
# (https://developers.openai.com/codex/config-advanced): given one argument,
# this script reports that as done.
#
# How a report reaches Elabrava is in ../lib/elabrava-report.sh. The hook
# prints nothing: Codex adds SessionStart's and UserPromptSubmit's output to
# the model's context. It needs jq.
if [[ -n ${1-} ]]; then
    elabrava_input=$1
else
    elabrava_input=$(cat)
fi
elabrava_app=codex
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=SCRIPTDIR/../lib/elabrava-report.sh
source "${here}/../lib/elabrava-report.sh"

if [[ -n ${1-} ]]; then
    event=$(elabrava_field .type)
    elabrava_session=$(elabrava_field '."thread-id"')
else
    event=$(elabrava_field .hook_event_name)
    elabrava_session=$(elabrava_field .session_id)
fi

kind=""
msg=""
case ${event} in
SessionStart)
    # compaction runs within a turn
    [[ $(elabrava_field .source) == compact ]] && exit 0
    state=idle
    ;;
UserPromptSubmit) state=working ;;
PostToolUse)
    elabrava_was_blocked || exit 0
    state=working
    ;;
PermissionRequest)
    state=blocked
    kind=permission
    msg=$(elabrava_line '.tool_input.description // ("Allow " + (.tool_name // "a tool") + "?")')
    ;;
Stop | agent-turn-complete) state="done" ;;
PostModelRequest)
    # a subagent's request names its agent
    [[ $(elabrava_field .status) == failed && -z $(elabrava_field .agent_id) ]] || exit 0
    state=error
    msg=$(elabrava_line '.error | if type == "object" then (.message // tostring) else . end')
    ;;
Interrupt) state=idle ;;
SessionEnd) state=clear ;;
*) exit 0 ;;
esac

title=""
[[ ${state} == clear ]] || title=$(elabrava_line '.cwd | split("/") | last')
elabrava_report "${state}" "${kind}" "${title}" "${msg}"
exit 0
