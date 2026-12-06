#!/usr/bin/env bash
# Report Gemini CLI's state to Elabrava with the program status protocol
# (OSC 7501), from Gemini CLI's hooks (https://geminicli.com/docs/hooks/ and
# https://geminicli.com/docs/hooks/reference/):
#
#   SessionStart                            idle
#   BeforeAgent                             working
#   AfterTool after a blocked state         working
#   Notification ToolPermission             blocked, kind=permission, with its message
#   AfterAgent                              done
#   SessionEnd                              clear
#
# Gemini CLI has no hook for a failed turn or a question to the person, so
# error and blocked with kind=question never come.
#
# How a report reaches Elabrava is in ../lib/elabrava-report.sh. Gemini CLI
# parses a hook's stdout as JSON, so the hook prints `{}` (no decision) and
# nothing else. It needs jq.
printf '{}\n'
elabrava_input=$(cat)
elabrava_app=gemini-cli
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=SCRIPTDIR/../lib/elabrava-report.sh
source "${here}/../lib/elabrava-report.sh"

elabrava_session=$(elabrava_field .session_id)
kind=""
msg=""
case $(elabrava_field .hook_event_name) in
SessionStart) state=idle ;;
BeforeAgent) state=working ;;
AfterTool)
    elabrava_was_blocked || exit 0
    state=working
    ;;
Notification)
    [[ $(elabrava_field .notification_type) == ToolPermission ]] || exit 0
    state=blocked
    kind=permission
    msg=$(elabrava_line .message)
    ;;
AfterAgent) state="done" ;;
SessionEnd) state=clear ;;
*) exit 0 ;;
esac

title=""
[[ ${state} == clear ]] || title=$(elabrava_line '.cwd | split("/") | last')
elabrava_report "${state}" "${kind}" "${title}" "${msg}"
exit 0
