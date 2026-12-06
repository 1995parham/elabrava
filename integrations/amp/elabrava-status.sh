#!/usr/bin/env bash
# Report Amp's state to Elabrava with the program status protocol (OSC 7501),
# for the Amp plugin elabrava.ts beside it (https://ampcode.com/manual/plugin-api).
# The plugin maps Amp's events and runs this script with the result as
# arguments, never through a shell:
#
#   elabrava-status.sh <state> [thread] [folder]
#
#   session.start                           idle
#   agent.start                             working
#   agent.end with status done              done
#   agent.end with status error             error
#   agent.end with status cancelled         idle (the person stopped the turn)
#   the plugin stopped (Amp quits)          clear
#
# Amp has no event for a permission prompt or a question to the person, so
# blocked never comes. The thread id names the state file and the folder's
# last part is the title. How a report reaches Elabrava is in
# ../lib/elabrava-report.sh. It prints nothing and needs jq.
state=${1-}
case ${state} in
idle | working | done | error | clear) ;;
*) exit 0 ;;
esac
elabrava_app=amp
elabrava_session=${2-}
elabrava_input=$(jq -n --arg cwd "${3-}" '{cwd: $cwd}' 2>/dev/null)
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=SCRIPTDIR/../lib/elabrava-report.sh
source "${here}/../lib/elabrava-report.sh"

title=""
[[ ${state} == clear ]] || title=$(elabrava_line '.cwd | split("/") | last')
elabrava_report "${state}" "" "${title}" ""
exit 0
