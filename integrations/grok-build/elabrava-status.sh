#!/usr/bin/env bash
# Report xAI's Grok Build TUI (`grok`) state to Elabrava with the program
# status protocol (OSC 7501), from Grok Build's hooks
# (https://docs.grok.com/build/features/hooks):
#
#   SessionStart                            idle
#   UserPromptSubmit                        working
#   Stop                                    done
#   StopFailure                             error (the turn ended with an API error)
#   SessionEnd                              clear
#
# The docs say only that Notification fires when "the agent sends a
# notification", with no fields and no word on permission prompts, so it is
# not mapped and blocked never comes; with no blocked state, PostToolUse has
# nothing to undo and is not mapped either. PermissionDenied is a denial,
# not a wait for the person. Subagents get no record of their own.
#
# The input is camelCase (hookEventName, sessionId, cwd); GROK_HOOK_EVENT
# names the event too. How a report reaches Elabrava is in
# ../lib/elabrava-report.sh. The hook prints nothing: Grok Build reads
# UserPromptSubmit's output as a decision. It needs jq.
elabrava_input=$(cat)
elabrava_app=grok-build
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=SCRIPTDIR/../lib/elabrava-report.sh
source "${here}/../lib/elabrava-report.sh"

elabrava_session=$(elabrava_field .sessionId)
event=$(elabrava_field .hookEventName)
case ${event:-${GROK_HOOK_EVENT-}} in
SessionStart) state=idle ;;
UserPromptSubmit) state=working ;;
Stop) state="done" ;;
StopFailure) state=error ;;
SessionEnd) state=clear ;;
*) exit 0 ;;
esac

title=""
[[ ${state} == clear ]] || title=$(elabrava_line '.cwd | split("/") | last')
elabrava_report "${state}" "" "${title}" ""
exit 0
