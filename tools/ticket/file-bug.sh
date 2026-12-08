#!/usr/bin/env bash
# file-bug.sh — file a bug in QA's bug template in the right Jira project (MD-3431).
#
# A bug found on PROD is a Bug: project BUGS, issue type Issue. A bug found on a PR,
# dev or stage is a Dev Bug: project SR, issue type Dev Bug. Both get a Priority
# (Medium when the reporter gives none) and start in Submitted. Nothing here sets
# Release blocker: QA's rule is that a person sets it, never an agent, so the script
# writes no field beyond the ones below. Environment goes in the description (its
# Jira field is not on the create screens yet).
#
# acli can't set Priority or the fields BUGS requires (Components, Browser, URL) on
# create, so this posts to Jira's REST API with ATLASSIAN_EMAIL + JIRA_API_TOKEN, as
# brief-attachment.sh does.
#
# Usage:
#   file-bug.sh create --variant bug|dev-bug --summary S --adf FILE [--priority P]
#                      [--component C --browser B --url U]   # all three for a bug
#                      [--dry-run]                           # print the payload only
#   file-bug.sh priority <KEY> <P>                           # set a ticket's Priority
#
# P is Highest, High, Medium, Low or Lowest. create prints {key, project, type,
# priority, status}; --dry-run prints the create payload and calls nothing.
# Env: ATLASSIAN_EMAIL, JIRA_API_TOKEN (not for --dry-run); JIRA_BASE (default
# https://facilitron.atlassian.net).
set -euo pipefail

usage() { sed -n '2,24p' "$0" >&2; exit 2; }
die() { echo "file-bug: $2" >&2; exit "$1"; }
command -v jq >/dev/null || die 3 "jq not on PATH"
BASE="${JIRA_BASE:-https://facilitron.atlassian.net}"

priority_valid() { case "$1" in Highest|High|Medium|Low|Lowest) return 0 ;; esac; return 1; }

# jira <method> <path> [<json body>]: one REST call, credentials on stdin (-K -) so
# they stay out of the process list. Prints the response body.
need_jira() {
  [ -n "${ATLASSIAN_EMAIL:-}" ] && [ -n "${JIRA_API_TOKEN:-}" ] || die 3 "set ATLASSIAN_EMAIL and JIRA_API_TOKEN"
  command -v curl >/dev/null || die 3 "curl not on PATH"
}
jira() {
  if [ -n "${3:-}" ]; then
    printf 'user = "%s:%s"\n' "$ATLASSIAN_EMAIL" "$JIRA_API_TOKEN" | curl -fsS -K - -X "$1" \
      -H 'Accept: application/json' -H 'Content-Type: application/json' --data-binary "$3" "$BASE$2"
  else
    printf 'user = "%s:%s"\n' "$ATLASSIAN_EMAIL" "$JIRA_API_TOKEN" | curl -fsS -K - -X "$1" \
      -H 'Accept: application/json' "$BASE$2"
  fi
}

case "${1:-}" in
  priority)
    KEY="${2:-}" P="${3:-}"
    [[ "$KEY" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] || die 2 "a Jira key is required (got: ${KEY:-nothing})"
    priority_valid "$P" || die 2 "priority is one of Highest, High, Medium, Low, Lowest (got: ${P:-nothing})"
    need_jira
    jira PUT "/rest/api/3/issue/$KEY" "$(jq -cn --arg p "$P" '{fields: {priority: {name: $p}}}')" >/dev/null \
      || die 4 "could not set $KEY's priority"
    jq -n --arg key "$KEY" --arg p "$P" '{key: $key, priority: $p}'
    exit 0 ;;
  create) shift ;;
  *) usage ;;
esac

VARIANT="" SUMMARY="" ADF="" PRIORITY=Medium COMPONENT="" BROWSER="" URL="" DRY=0
need_val() { [ "$#" -ge 2 ] && [ -n "$2" ] && [ "${2#--}" = "$2" ] || die 2 "$1 needs a value"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --variant)   need_val "$1" "${2:-}"; VARIANT="$2"; shift 2 ;;
    --summary)   need_val "$1" "${2:-}"; SUMMARY="$2"; shift 2 ;;
    --adf)       need_val "$1" "${2:-}"; ADF="$2"; shift 2 ;;
    --priority)  need_val "$1" "${2:-}"; PRIORITY="$2"; shift 2 ;;
    --component) need_val "$1" "${2:-}"; COMPONENT="$2"; shift 2 ;;
    --browser)   need_val "$1" "${2:-}"; BROWSER="$2"; shift 2 ;;
    --url)       need_val "$1" "${2:-}"; URL="$2"; shift 2 ;;
    --dry-run)   DRY=1; shift ;;
    *) die 2 "unknown arg: $1" ;;
  esac
done

case "$VARIANT" in
  bug)     PROJECT=BUGS TYPE_ID=10243 TYPE_NAME=Issue ;;
  dev-bug) PROJECT=SR   TYPE_ID=10924 TYPE_NAME="Dev Bug" ;;
  *) die 2 "--variant is bug (found on PROD) or dev-bug (found on a PR, dev or stage)" ;;
esac
[ -n "$SUMMARY" ] || die 2 "--summary is required"
[ -f "$ADF" ] || die 2 "--adf names no file: ${ADF:-nothing}"
jq -e '.type == "doc"' "$ADF" >/dev/null 2>&1 || die 2 "$ADF is not an ADF document (convert it with md-to-adf.mjs)"
priority_valid "$PRIORITY" || die 2 "--priority is one of Highest, High, Medium, Low, Lowest (got: $PRIORITY)"
if [ "$VARIANT" = bug ]; then
  # BUGS requires these three on its create screen.
  [ -n "$COMPONENT" ] && [ -n "$BROWSER" ] && [ -n "$URL" ] \
    || die 2 "a Bug in BUGS needs --component, --browser and --url"
fi

PAYLOAD="$(jq -cn --slurpfile adf "$ADF" --arg project "$PROJECT" --arg type "$TYPE_ID" --arg summary "$SUMMARY" \
  --arg priority "$PRIORITY" --arg component "$COMPONENT" --arg browser "$BROWSER" --arg url "$URL" '
  {fields: ({project: {key: $project}, issuetype: {id: $type}, summary: $summary,
             description: $adf[0], priority: {name: $priority}}
            + (if $project == "BUGS" then {components: [{name: $component}],
                 customfield_10996: $browser, customfield_10999: $url} else {} end))}')"
if [ "$DRY" = 1 ]; then printf '%s\n' "$PAYLOAD"; exit 0; fi
need_jira

KEY="$(jira POST /rest/api/3/issue "$PAYLOAD" | jq -r '.key // empty')" || true
[ -n "$KEY" ] || die 4 "Jira did not create the $TYPE_NAME in $PROJECT"

# Agent-created bugs start in Submitted (QA's rule).
STATUS="$(jira GET "/rest/api/3/issue/$KEY?fields=status" | jq -r '.fields.status.name // ""')" || STATUS=""
if [ "$STATUS" != Submitted ]; then
  TID="$(jira GET "/rest/api/3/issue/$KEY/transitions" \
    | jq -r '[.transitions[]? | select(.to.name == "Submitted")][0].id // empty')" || TID=""
  [ -n "$TID" ] || die 5 "created $KEY in ${STATUS:-an unknown status}, with no transition to Submitted; move it by hand"
  jira POST "/rest/api/3/issue/$KEY/transitions" "$(jq -cn --arg id "$TID" '{transition: {id: $id}}')" >/dev/null \
    || die 5 "created $KEY, but could not move it to Submitted; move it by hand"
  STATUS=Submitted
fi
jq -n --arg key "$KEY" --arg project "$PROJECT" --arg type "$TYPE_NAME" --arg priority "$PRIORITY" --arg status "$STATUS" \
  '{key: $key, project: $project, type: $type, priority: $priority, status: $status}'
