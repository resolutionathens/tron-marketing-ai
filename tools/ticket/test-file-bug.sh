#!/usr/bin/env bash
# Offline test for file-bug.sh (MD-3431): a stub curl records each request and
# answers as Jira does, so nothing reaches the network.
#
#   bash tools/ticket/test-file-bug.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SH="$HERE/file-bug.sh"
PASS=0
pass() { echo "  ✓ $*"; PASS=$((PASS+1)); }
fail() { echo "  ✗ $*" >&2; exit 1; }
command -v jq >/dev/null || { echo "SKIP: jq not on PATH"; exit 77; }

STUB="$(mktemp -d "${TMPDIR:-/tmp}/file-bug-stub.XXXXXX")"
trap 'rm -rf "$STUB"' EXIT
cat > "$STUB/curl" <<'SH'
#!/usr/bin/env bash
# Log "<METHOD> <URL>" and the body; answer the way Jira does for that call.
method=GET body="" url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2 ;;
    --data-binary) body="$2"; shift 2 ;;
    -H|-K) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
cat > "$FB_STUB_DIR/stdin.last"
printf '%s %s\n' "$method" "$url" >> "$FB_STUB_DIR/calls"
[ -n "$body" ] && printf '%s\n' "$body" >> "$FB_STUB_DIR/bodies"
case "$method $url" in
  "POST "*/rest/api/3/issue) [ "${FB_STUB_FAIL:-}" = 1 ] && exit 22; printf '{"key":"SR-9"}' ;;
  "GET "*"?fields=status") printf '{"fields":{"status":{"name":"%s"}}}' "${FB_STUB_STATUS:-Backlog}" ;;
  "GET "*/transitions)
    if [ "${FB_STUB_NO_SUBMITTED:-}" = 1 ]; then printf '{"transitions":[{"id":"7","to":{"name":"In Development"}}]}'
    else printf '{"transitions":[{"id":"7","to":{"name":"In Development"}},{"id":"11","to":{"name":"Submitted"}}]}'; fi ;;
  *) : ;;
esac
SH
chmod +x "$STUB/curl"
printf '{"type":"doc","version":1,"content":[]}' > "$STUB/desc.json"
run() { rm -f "$STUB/calls" "$STUB/bodies"; PATH="$STUB:$PATH" FB_STUB_DIR="$STUB" ATLASSIAN_EMAIL="${E-a@b.c}" JIRA_API_TOKEN="${T-tok}" bash "$SH" "$@"; }
TITLE='[BE] Reservations > Cancel: the cancel fee is charged twice'

echo "file-bug:"
# A Dev Bug goes to SR as a Dev Bug, Priority Medium unless given, and starts in Submitted.
OUT="$(run create --variant dev-bug --summary "$TITLE" --adf "$STUB/desc.json")"
[[ "$(jq -c . <<<"$OUT")" == '{"key":"SR-9","project":"SR","type":"Dev Bug","priority":"Medium","status":"Submitted"}' ]] || fail "prints the Dev Bug (got: $OUT)"
P="$(head -1 "$STUB/bodies")"
[[ "$(jq -c '.fields | [.project.key, .issuetype.id, .summary, .priority.name, .description.type]' <<<"$P")" == "[\"SR\",\"10924\",\"$TITLE\",\"Medium\",\"doc\"]" ]] \
  || fail "posts an SR Dev Bug with Priority Medium (got: $P)"
grep -qx 'POST https://facilitron.atlassian.net/rest/api/3/issue/SR-9/transitions' "$STUB/calls" || fail "moves the new bug to Submitted"
[[ "$(sed -n 2p "$STUB/bodies")" == '{"transition":{"id":"11"}}' ]] || fail "uses the transition that leads to Submitted"
grep -q 'tok' "$STUB/calls" && fail "the token must not be in curl's arguments"
grep -qx 'user = "a@b.c:tok"' "$STUB/stdin.last" || fail "credentials reach curl on stdin"
pass "a Dev Bug: SR, Dev Bug, Priority Medium by default, moved to Submitted"

# A Bug goes to BUGS as an Issue with the fields BUGS requires, and the given priority.
run create --variant bug --summary "$TITLE" --adf "$STUB/desc.json" --priority High \
  --component 'S&R' --browser Chrome --url https://www.facilitron.com/x --dry-run > "$STUB/payload.json"
[[ "$(jq -c '.fields | [.project.key, .issuetype.id, .priority.name, .components[0].name, .customfield_10996, .customfield_10999]' "$STUB/payload.json")" \
  == '["BUGS","10243","High","S&R","Chrome","https://www.facilitron.com/x"]' ]] || fail "a Bug is a BUGS Issue with Components, Browser and URL (got: $(cat "$STUB/payload.json"))"
[ ! -e "$STUB/calls" ] || fail "--dry-run calls nothing"
pass "a Bug: BUGS, Issue, the given Priority, Components, Browser and URL; --dry-run calls nothing"

# Release blocker is a person's call: no payload ever carries a field beyond the known set.
for args in "--variant dev-bug" "--variant bug --component FIT --browser API --url https://x.y"; do
  KEYS="$(run create $args --summary "$TITLE" --adf "$STUB/desc.json" --dry-run | jq -r '.fields | keys | join(",")')"
  case "$KEYS" in
    description,issuetype,priority,project,summary|components,customfield_10996,customfield_10999,description,issuetype,priority,project,summary) ;;
    *) fail "the payload writes only the known fields (got: $KEYS)" ;;
  esac
done
rc=0; run create --variant dev-bug --summary "$TITLE" --adf "$STUB/desc.json" --release-blocker yes >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "there is no way to set Release blocker (got: $rc)"
pass "no field beyond the known set, and no Release blocker"

# Already Submitted: no transition.
FB_STUB_STATUS=Submitted run create --variant dev-bug --summary "$TITLE" --adf "$STUB/desc.json" >/dev/null
grep -q '/transitions' "$STUB/calls" && fail "a bug already in Submitted is not moved"
# No way to Submitted: exit 5, naming the key.
rc=0; ERR="$(FB_STUB_NO_SUBMITTED=1 run create --variant dev-bug --summary "$TITLE" --adf "$STUB/desc.json" 2>&1 >/dev/null)" || rc=$?
[[ "$rc" == 5 && "$ERR" == *"created SR-9"* ]] || fail "no transition to Submitted exits 5 and names the key (got: $rc $ERR)"
rc=0; FB_STUB_FAIL=1 run create --variant dev-bug --summary "$TITLE" --adf "$STUB/desc.json" >/dev/null 2>&1 || rc=$?
[[ "$rc" == 4 ]] || fail "a failed create exits 4 (got: $rc)"
pass "Submitted already: no move; no way to Submitted: exit 5 with the key; a failed create: exit 4"

OUT="$(run priority BUGS-5 Low)"
[[ "$(jq -c . <<<"$OUT")" == '{"key":"BUGS-5","priority":"Low"}' ]] || fail "priority prints the ticket (got: $OUT)"
grep -qx 'PUT https://facilitron.atlassian.net/rest/api/3/issue/BUGS-5' "$STUB/calls" || fail "priority edits the ticket"
[[ "$(cat "$STUB/bodies")" == '{"fields":{"priority":{"name":"Low"}}}' ]] || fail "priority writes only the priority"
pass "priority sets an existing ticket's Priority and nothing else"

printf 'not json' > "$STUB/bad.json"
for args in "create --variant prod --summary x --adf $STUB/desc.json" \
            "create --variant dev-bug --adf $STUB/desc.json" \
            "create --variant dev-bug --summary x --adf $STUB/none.json" \
            "create --variant dev-bug --summary x --adf $STUB/bad.json" \
            "create --variant dev-bug --summary x --adf $STUB/desc.json --priority Urgent" \
            "create --variant bug --summary x --adf $STUB/desc.json --component FIT" \
            "priority bugs-5 Low" "priority BUGS-5 Urgent" "send"; do
  rc=0; run $args >/dev/null 2>&1 || rc=$?
  [[ "$rc" == 2 ]] || fail "bad arguments ($args) exit 2 (got: $rc)"
done
rc=0; E='' run create --variant dev-bug --summary x --adf "$STUB/desc.json" >/dev/null 2>&1 || rc=$?
[[ "$rc" == 3 ]] || fail "missing credentials exit 3 (got: $rc)"
pass "fails plainly on a bad variant, summary, ADF, priority, BUGS field, key or credentials"

echo "file-bug: $PASS checks passed"
