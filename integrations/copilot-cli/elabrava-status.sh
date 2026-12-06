#!/usr/bin/env bash
# Report GitHub Copilot CLI's state to Elabrava with the program status
# protocol (OSC 7501), from Copilot CLI's hooks
# (https://docs.github.com/en/copilot/reference/hooks-configuration). The
# hooks use the camelCase events, whose input names no event, so each hook
# gives its event as the argument:
#
#   sessionStart                            idle
#   userPromptSubmitted                     working
#   postToolUse after a blocked state       working
#   notification permission_prompt          blocked, kind=permission, with its message
#   notification elicitation_dialog         blocked, kind=question, with its message
#   agentStop                               done
#   errorOccurred, not recoverable          error, with the error's message
#   sessionEnd                              clear
#
# How a report reaches Elabrava is in ../lib/elabrava-report.sh. The hook
# prints nothing (empty output is no decision). It needs jq.
elabrava_input=$(cat)
elabrava_app=copilot-cli
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=SCRIPTDIR/../lib/elabrava-report.sh
source "${here}/../lib/elabrava-report.sh"

elabrava_session=$(elabrava_field .sessionId)
kind=""
msg=""
case ${1-} in
sessionStart) state=idle ;;
userPromptSubmitted) state=working ;;
postToolUse)
    elabrava_was_blocked || exit 0
    state=working
    ;;
notification)
    case $(elabrava_field .notification_type) in
    permission_prompt) kind=permission ;;
    elicitation_dialog) kind=question ;;
    *) exit 0 ;;
    esac
    state=blocked
    msg=$(elabrava_line .message)
    ;;
agentStop) state="done" ;;
errorOccurred)
    # a recoverable error lets the turn go on
    [[ $(jq -r '.recoverable == true' <<<"${elabrava_input}" 2>/dev/null) == true ]] && exit 0
    state=error
    msg=$(elabrava_line '.error | if type == "object" then (.message // tostring) else . end')
    ;;
sessionEnd) state=clear ;;
*) exit 0 ;;
esac

title=""
[[ ${state} == clear ]] || title=$(elabrava_line '.cwd | split("/") | last')
elabrava_report "${state}" "${kind}" "${title}" "${msg}"
exit 0
