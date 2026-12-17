#!/usr/bin/env bash
# Smoke for rubric-lib.sh + rubric-lint.sh — the deterministic backbone of
# tron:ticket-lint and the rubric it shares with tron:create-ticket and SCOUT
# triage. Everything here is offline: marker parsing, placeholder detection,
# type normalization, the verdict ladder, and the --file/stdin CLI path.
#
#   bash tools/ticket/test-rubric-lint.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
LIB="$HERE/rubric-lib.sh"
CLI="$HERE/rubric-lint.sh"
PASS=0
pass() { echo "  ✓ $*"; PASS=$((PASS+1)); }
fail() { echo "  ✗ $*" >&2; exit 1; }
case_pids=()
wait_cases() {
  local pid failed=0
  [ "${#case_pids[@]}" -gt 0 ] || return 0
  for pid in "${case_pids[@]}"; do wait "$pid" || failed=1; done
  case_pids=()
  [ "$failed" -eq 0 ] || fail "parallel case failed"
}
queue_case() {
  case_pids+=("$1")
  [ "${#case_pids[@]}" -lt 4 ] || wait_cases
}

# shellcheck source=/dev/null
source "$LIB"

echo "rubric smoke:"

# --- marker value + presence -------------------------------------------------
TXT='Done: Ship the BAS logo swap
Type: engineering
Context: https://figma.com/file/abc?node-id=1:2
Decision: TBD'

[[ "$(rb_marker_value "$TXT" Done)" == "Ship the BAS logo swap" ]] || fail "rb_marker_value Done"
[[ "$(rb_marker_value "$TXT" Context)" == "https://figma.com/file/abc?node-id=1:2" ]] \
  || fail "rb_marker_value keeps URL colon (got: $(rb_marker_value "$TXT" Context))"
[[ "$(rb_marker_value "$TXT" Missing)" == "" ]] || fail "rb_marker_value absent → empty"
pass "rb_marker_value extracts value, preserves URL colons, empty when absent"
shopt -u nocasematch
rb_marker_value "$TXT" done >/dev/null
! shopt -q nocasematch || fail "marker lookup preserves disabled nocasematch"
shopt -s nocasematch
rb_marker_value "$TXT" done >/dev/null
shopt -q nocasematch || fail "marker lookup preserves enabled nocasematch"
shopt -u nocasematch
[[ "$(rb_marker_value $' Done: first\nDone: second' done)" == first ]] || fail "marker lookup takes first case-insensitive match"
[[ "$(rb_bug_value $'Actual:\tempty\tvalue\nActual:\tsecond' Actual:)" == $'empty\tvalue' ]] || fail "bug value keeps tabs and the first match"
rb_bug_value '' '' && fail "empty bug fields have no value"
pass "marker lookup preserves shell options and first values"

rb_marker_present "$TXT" Done    || fail "Done should be present"
rb_marker_present "$TXT" Decision && fail "Decision=TBD should read as absent"
rb_marker_present "$TXT" Type    || fail "Type should be present"
pass "rb_marker_present treats TBD/placeholder as absent"

# Intent is an optional, one-sentence outcome marker. It parses through the
# canonical marker primitive but never participates in the verdict ladder.
INTENT='Intent: District staff can identify the correct enrollment workflow without support'
[[ "$(rb_marker_value "$INTENT" Intent)" == "District staff can identify the correct enrollment workflow without support" ]] \
  || fail "rb_marker_value Intent"
rb_marker_present "$INTENT" Intent || fail "Intent should be present"
pass "Intent parses as a machine-readable outcome marker"

# case-insensitive key + <bracketed> placeholder
CI='done: lower key still counts
type: <engineering | design | content | campaign-asset | cms>'
rb_marker_present "$CI" Done || fail "case-insensitive Done key"
rb_marker_present "$CI" Type && fail "<bracketed> template stub should read as absent"
pass "keys match case-insensitively; <bracketed> stubs read as absent"

# --- value realness ----------------------------------------------------------
for bad in "" "  " "TBD" "todo" "???" "-" "n/a" "NA" "<figma url>"; do
  rb_value_is_real "$bad" && fail "rb_value_is_real should reject '$bad'"
done
for good in "news" "https://x.y" "a real answer"; do
  rb_value_is_real "$good" || fail "rb_value_is_real should accept '$good'"
done
pass "rb_value_is_real rejects blanks/placeholders, accepts real values"
rb_value_is_real $'\nTBD' || fail "a leading newline makes TBD a multiline value"
rb_pilot_value_is_real $'\nTBD' || fail "a leading newline makes TBD a multiline pilot value"
pass "multiline placeholder values keep their leading newline"

# --- type normalization ------------------------------------------------------
[[ "$(rb_type 'Type: Engineering')" == engineering ]] || fail "Type: Engineering → engineering"
[[ "$(rb_type 'Type: content')"     == content ]]     || fail "Type: content → content"
[[ "$(rb_type 'Type: design work')" == design ]]      || fail "Type: 'design work' → design"
[[ "$(rb_type 'Type: campaign-asset')" == campaign-asset ]] \
  || fail "Type: campaign-asset → campaign-asset"
[[ "$(rb_type 'Type: cms edit')" == cms ]] || fail "Type: 'cms edit' → cms"
[[ "$(rb_type 'Type: marketing')"   == "" ]]          || fail "unknown type → empty"
pass "rb_type normalizes every rubric work type, empty for unknown"

# --- deliverable values + shared locator vocabulary --------------------------
[[ "$(rb_deliverable_types campaign-asset)" == "image|pdf|print|merch|collateral" ]] \
  || fail "campaign-asset deliverable values drifted"
[[ "$(rb_deliverable_types cms)" == "page-edit|bugfix|content-update" ]] \
  || fail "cms deliverable values drifted"
[[ "$(rb_resolvable_locator_markers)" == "Figma|Draft|Edit URL|Verify URL" ]] \
  || fail "resolvable locator marker set drifted"
[[ "$(rb_placement_context_markers)" == "Campaign|Lands|Destination" ]] \
  || fail "placement context marker set drifted"
pass "deliverables and locator classes are explicit and deterministic"

# --- verdict ladder ----------------------------------------------------------
[[ "$(rb_verdict 'random prose with no markers')" == "none: needs human direction" ]] \
  || fail "no markers → none"

# Done + Deliverable type present, but Type/Context missing → low
LOWT='Done: X
Deliverable type: pr'
[[ "$(rb_verdict "$LOWT")" == "low: needs enrichment" ]] \
  || fail "spine gap → low (got: $(rb_verdict "$LOWT"))"

# rubric-version 5 (MD-3405): engineering is a pilot type, graded against
# pilot-template.md for its stage (rb_verdict's third argument, default created).
# The ladder keeps its four steps.
PILOT_HEAD='Done: Swap the BAS logo across the footer
Intent: Visitors recognise the current BAS brand across the site
Type: engineering
Deliverable type: pr
Stakeholder: Ian Kennedy
Engineer: Ian Kennedy
Context: https://x.y/brief
Decision: 2026-07-20; Ian signs off'
PILOT_BODY='PR: [add PR]   Test Branch: [add link]   Branch: [add name]

## 1. Problem
As a visitor, I need the current logo so that I recognise the brand.
Today: the footer shows the legacy mark.

## 2. Scope
In scope: the footer
Out of scope: the header

## 3. Pages & Roles
| Page / entry point (path) | Roles that see or do this | Roles explicitly excluded |
|---|---|---|
| every page | visitors | none |

## 4. Pre-conditions & Test Data
- Settings, flags or org config: none

## 5. Acceptance Criteria
Same numbers as the header.

**AC1** The footer shows the new logo

**AC2** The old logo file is gone

## 6. Design, Links & Decisions
| Date | Decision or open question | Owner | Status |
|---|---|---|---|
| 2026-07-20 | Keep the footer layout | Ian | Decided |

## 7. Change log
| Date | Change | Added / Removed / Changed | Requested by | ACs affected |
|---|---|---|---|---|'
# A fenced pilot ticket: <header lines> then the sections.
pilot() { printf '```text\n%s\n```\n\n%s\n' "$1" "$PILOT_BODY"; }
ENG_ACS='Acceptance criteria:
- AC1 The footer shows the new logo on every page
- AC2 The old logo file is no longer in the bundle'
HIGHT="$(pilot "$PILOT_HEAD
Repo: marketing-pages
Affected paths: components/Footer.vue
$ENG_ACS")"
for st in created ready kickoff review; do
  [[ "$(rb_verdict "$HIGHT" 0 "$st")" == "high: actionable" ]] \
    || fail "full pilot engineering ticket → high at $st (got: $(rb_verdict "$HIGHT" 0 "$st"))"
done

# The spine without a Stakeholder → low; with one but no section 1 → medium.
MEDT='Done: Swap the logo
Type: engineering
Deliverable type: pr
Context: https://x.y/brief'
[[ "$(rb_verdict "$MEDT")" == "low: needs enrichment" ]] \
  || fail "pilot spine without Stakeholder → low (got: $(rb_verdict "$MEDT"))"
[[ "$(rb_missing "$MEDT")" == *"spine:Stakeholder"* ]] || fail "missing Stakeholder is a spine gap"
[[ "$(rb_verdict "$(pilot "$PILOT_HEAD")" 0 created)" == "high: actionable" ]] \
  || fail "a created ticket needs no Repo, paths or criteria yet"
[[ "$(rb_verdict "$PILOT_HEAD")" == "medium: routable but thin" ]] \
  || fail "no section 1 → medium"
[[ "$(rb_missing "$PILOT_HEAD")" == *"section:section 1. Problem"* ]] || fail "section 1 named when missing"

# Intent is required from created in the pilot template (no longer advisory).
NOINTENT="$(printf '%s\n' "$HIGHT" | grep -v '^Intent:')"
[[ "$(rb_verdict "$NOINTENT")" == "medium: routable but thin" ]] || fail "a pilot ticket without Intent → medium"
[[ "$(rb_missing "$NOINTENT")" == *"section:Intent"* ]] || fail "missing Intent is named"
[[ "$(rb_verdict "${HIGHT/Intent: Visitors recognise the current BAS brand across the site/Intent: TBD}")" == "medium: routable but thin" ]] \
  || fail "a placeholder Intent is no Intent"

# Without a Repo marker, a valid summary PREFIX still stands in at kickoff.
NOREPO="$(printf '%s\n' "$HIGHT" | grep -v '^Repo:')"
[[ "$(rb_verdict "$NOREPO" 0 kickoff)" == "medium: routable but thin" ]] \
  || fail "no Repo, no prefix → medium at kickoff"
[[ "$(rb_verdict "$NOREPO" 1 kickoff)" == "high: actionable" ]] \
  || fail "no Repo marker but prefix_ok=1 → high at kickoff"
[[ "$(rb_verdict "$NOREPO" 0 ready)" == "high: actionable" ]] \
  || fail "Repo isn't required before kickoff"
pass "verdict ladder: none → low → medium → high, PREFIX satisfies Repo"
pass "pilot engineering tickets require Stakeholder and Intent from created"

# --- acceptance criteria must describe reviewable change properties ----------
COMMAND_GATE='Acceptance criteria:
- bun run docs:check exits 0
- bun run docs:check passes
- bun run docs:check passes.
- bun run docs:check succeeds
- the suite passes
- CI is green'
[[ "$(rb_command_gate_criteria "$COMMAND_GATE")" == *"bun run docs:check exits 0"* ]] \
  || fail "command exit-code criterion should be flagged"
[[ "$(rb_command_gate_criteria "$COMMAND_GATE")" == *"bun run docs:check passes"* ]] \
  || fail "command-pass criterion should be flagged"
[[ "$(rb_command_gate_criteria "$COMMAND_GATE")" == *"bun run docs:check succeeds"* ]] \
  || fail "command-success criterion should be flagged"
[[ "$(rb_command_gate_criteria "$COMMAND_GATE")" == *"the suite passes"* ]] \
  || fail "suite-pass criterion should be flagged"
[[ "$(rb_command_gate_criteria "$COMMAND_GATE")" == *"CI is green"* ]] \
  || fail "CI-green criterion should be flagged"
[[ "$(rb_acceptance_criteria_valid "$COMMAND_GATE")" != 0 ]] \
  || fail "command-only acceptance criteria should be invalid"

COMMAND_NEAR_MISS='Acceptance criteria:
- The command reports a stale pointer when the sync file is older than the manifest'
[[ -z "$(rb_command_gate_criteria "$COMMAND_NEAR_MISS")" ]] \
  || fail "observable command behaviour must not be flagged"
rb_acceptance_criteria_valid "$COMMAND_NEAR_MISS" \
  || fail "observable command behaviour should be valid"

UPPERCASE_GATE='ACCEPTANCE CRITERIA:
- bun run docs:check exits 0'
[[ "$(rb_command_gate_criteria "$UPPERCASE_GATE")" == *"bun run docs:check exits 0"* ]] \
  || fail "uppercase acceptance-criteria header should still flag a command gate"
[[ "$(rb_acceptance_criteria_valid "$UPPERCASE_GATE")" != 0 ]] \
  || fail "uppercase command-only acceptance criteria should be invalid"
pass "command-result acceptance criteria are invalid; observable command behaviour is valid"

# --- acceptance criteria name something checkable (SR-6176) ------------------
# Baton drafted "Done: shouldn't all staging pages be https?" and an acceptance
# criterion ending in the same question. A question, or a criterion that checks
# nothing, keeps the ticket below high: actionable. Since rubric-version 5 the
# engineering base is a pilot ticket (unfenced, so the criteria appended below
# are still its header's); the rule holds at every stage.
CHECKABLE_BASE='## 1. Problem
As a staff member, I need Favorites over https so that the browser trusts it.

Done: The Favorites page loads over https on staging
Intent: Staff reach Favorites without a browser warning
Type: engineering
Deliverable type: bugfix
Stakeholder: Ian Kennedy
Context: https://facilitron.atlassian.net/browse/SR-6176
Decision: 2026-11-16; Ian decided and signs off
Repo: Facilitron/facilitron
Affected paths: /favorites
Acceptance criteria:'
for ac in \
  'On /, click Favorites: shouldn’t all staging pages be https?' \
  "AC1 On /, click Favorites: shouldn't all staging pages be https?" \
  'Is the page https' \
  'Can we add a map' \
  'Why does Escape close the whole panel' \
  'It works' \
  'On /, click Favorites: as expected' \
  'None yet: the reviewer decides the expected result'; do
  (
  T="$CHECKABLE_BASE
- $ac"
  [[ -n "$(rb_uncheckable_criteria "$T")" ]] || fail "uncheckable criterion should be flagged: $ac"
  [[ "$(rb_verdict "$T")" == "medium: routable but thin" ]] \
    || fail "uncheckable criterion should hold the verdict at medium: $ac (got: $(rb_verdict "$T"))"
  ) & queue_case "$!"
done
wait_cases
[[ "$(rb_uncheckable_criteria "$CHECKABLE_BASE
- Is the page https")" == question$'\t'"Is the page https" ]] \
  || fail "a verb-first question is reported as a question"
[[ "$(rb_uncheckable_criteria "$CHECKABLE_BASE
- It works")" == vague$'\t'"It works" ]] \
  || fail "a criterion that checks nothing is reported as vague"
for ac in \
  'On /favorites: the address bar shows https://facilities.staging.facilitron.com/favorites' \
  'On /, “Old” is replaced by “Need help?”' \
  'On /, “Old” is replaced by “Help: Need help?”' \
  'The button reads "Need help?"' \
  'Does nothing when the menu is open no longer happens: the Search dialog opens' \
  'Should open the Search dialog when Search is tapped'; do
  (
  T="$CHECKABLE_BASE
- $ac"
  [[ -z "$(rb_uncheckable_criteria "$T")" ]] || fail "checkable criterion must not be flagged: $ac"
  [[ "$(rb_verdict "$T")" == "high: actionable" ]] || fail "checkable criterion should lint high: $ac"
  ) & queue_case "$!"
done
wait_cases
# A command gate is reported once, as a gate.
[[ -z "$(rb_uncheckable_criteria "$CHECKABLE_BASE
- the suite passes")" ]] || fail "a command gate is not also reported as uncheckable"
# A Done that asks is no Done; an Intent that asks is no Intent.
QDONE="$(printf '%s\n' "$CHECKABLE_BASE" | sed 's/^Done: .*/Done: shouldn’t all staging pages be https?/')
- On /favorites: the page loads over https"
[[ "$(rb_verdict "$QDONE")" == "none: needs human direction" ]] || fail "a question as Done needs human direction"
QJSON="$(printf '%s\n' "$QDONE" | sed 's/^Intent: .*/Intent: is it https?/' | bash "$CLI")"
# A pilot ticket requires Intent, so a question there is a section gap (rubric-version 5).
[[ "$(jq -r '.missing.section | join(",")' <<< "$QJSON")" == *Intent* ]] || fail "a question as Intent is reported missing"
[[ "$(jq -r '.issues | join("\n")' <<< "$QJSON")" == *"Done is a question: shouldn’t all staging pages be https?."* ]] \
  || fail "lint names the question in Done"
[[ "$(jq -r '.issues | join("\n")' <<< "$QJSON")" == *"Intent is a question: is it https?."* ]] \
  || fail "lint names the question in Intent"
# An Intent that asks keeps an otherwise complete ticket below high.
QINTENT="Intent: is it https?
$CHECKABLE_BASE
- On /favorites: the page loads over https"
[[ "$(rb_verdict "$QINTENT")" == "medium: routable but thin" ]] || fail "a question as Intent keeps the ticket below high"
[[ "$(rb_verdict "$(printf '%s\n' "$QINTENT" | sed 's/^Intent: .*/Intent: Visitors reach Favorites over https/')")" == "high: actionable" ]] \
  || fail "the same ticket with a stated Intent lints high"
# A quoted value ending in a question mark is copy, not a question.
[[ "$(rb_verdict "$(printf '%s\n' "$CHECKABLE_BASE" | sed 's/^Done: .*/Done: The button reads “Need help?”/')
- On /, “Old” is replaced by “Need help?”")" == "high: actionable" ]] || fail "a Done quoting copy with a question mark is a statement"
[[ "$(rb_verdict "$(printf '%s\n' "$CHECKABLE_BASE" | sed 's/^Done: .*/Done: The button reads "Need help?"/')
- The button reads "Need help?"")" == "high: actionable" ]] || fail "straight-quoted copy with a question mark is a statement"
QLINT="$(printf '%s\n' "$CHECKABLE_BASE
- It works
- Is the page https" | bash "$CLI")"
[[ "$(jq -r '.verdict' <<< "$QLINT")" == "medium: routable but thin" ]] || fail "lint verdict holds at medium"
[[ "$(jq -r '.issues[0]' <<< "$QLINT")" == "Acceptance criterion names no outcome anyone can check: It works. Name one thing a person or a browser test can check pass or fail (an address, a text, an element's state, a response)." ]] \
  || fail "lint explains a vague criterion"
[[ "$(jq -r '.issues[1]' <<< "$QLINT")" == "Acceptance criterion is a question, not something to check: Is the page https. Keep the question for the reviewer, and state here one outcome a person or a browser test can check pass or fail." ]] \
  || fail "lint explains a question criterion"
pass "a question or an uncheckable criterion keeps a ticket below high; quoted copy and statements pass"

# --- full content + design ticket → high ------------------------------------
CONT='Done: Publish the HVAC maintenance guide
Type: content
Deliverable type: guide
Context: https://docs.google.com/document/d/xyz
Destination: guide
Format: article
SEO target: preventive maintenance plan
Draft: https://docs.google.com/document/d/xyz'
[[ "$(rb_verdict "$CONT")" == "high: actionable" ]] || fail "full content ticket → high"

DES='Done: Design the ticketing product illustration
Type: design
Deliverable type: figma
Context: https://figma.com/file/abc
Figma: https://figma.com/file/abc?node-id=1:2
Format: 1200x630 PNG
Brand refs: tron- palette
Lands: /product/ticketing hero'
[[ "$(rb_verdict "$DES")" == "high: actionable" ]] || fail "full design ticket → high"
pass "full content and design tickets → high"

# --- full campaign asset ticket → high; missing campaign → medium ------------
CAMPAIGN='Done: Produce the pillow design for the welcome kit
Type: campaign-asset
Deliverable type: print
Context: https://facilitron.atlassian.net/browse/MCR-394
Campaign: FU6 Welcome Kit > Pillows (MCR-393)
Asset: Pillow Design
Format: print-ready PDF
Lands: campaign production folder'
[[ "$(rb_verdict "$CAMPAIGN")" == "high: actionable" ]] \
  || fail "full campaign-asset ticket → high (got: $(rb_verdict "$CAMPAIGN"))"

CAMPAIGN_NO_LOCATOR='Done: Produce the pillow design for the welcome kit
Type: campaign-asset
Deliverable type: print
Context: https://facilitron.atlassian.net/browse/MCR-394
Asset: Pillow Design
Format: print-ready PDF
Lands: campaign production folder'
[[ "$(rb_verdict "$CAMPAIGN_NO_LOCATOR")" == "medium: routable but thin" ]] \
  || fail "campaign-asset without Campaign hierarchy → medium"
[[ "$(rb_missing "$CAMPAIGN_NO_LOCATOR")" == *"section:Campaign"* ]] \
  || fail "campaign-asset without hierarchy flags Campaign"
pass "campaign-asset requires its campaign locator and other section markers"

CAMPAIGN_BAD_DELIVERABLE="${CAMPAIGN/Deliverable type: print/Deliverable type: zzz-not-real}"
[[ "$(rb_verdict "$CAMPAIGN_BAD_DELIVERABLE")" == "none: needs human direction" ]] \
  || fail "invalid campaign-asset deliverable → none"
[[ "$(rb_missing "$CAMPAIGN_BAD_DELIVERABLE")" == *"spine:Deliverable type"* ]] \
  || fail "invalid deliverable is reported as a spine gap"
rb_deliverable_type_valid "$CAMPAIGN" campaign-asset \
  || fail "valid campaign-asset deliverable rejected"
rb_deliverable_type_valid "$CAMPAIGN_BAD_DELIVERABLE" campaign-asset \
  && fail "invalid campaign-asset deliverable accepted"
pass "Deliverable type must match the selected Type's value table"

# --- hosted CMS edit requires edit + verify locations ------------------------
CMS='Done: Fix the Stewardship Awards page layout
Type: cms
Deliverable type: bugfix
Context: https://facilitron.atlassian.net/browse/MCR-414
CMS: HubSpot
Edit URL: https://app.hubspot.com/pages/46442771/editor/216811382540/content
Verify URL: https://info.facilitron.com/stewardship-awards-2026?hs_preview=eQbTwLgt-216811382540'
[[ "$(rb_verdict "$CMS")" == "high: actionable" ]] \
  || fail "full cms ticket → high (got: $(rb_verdict "$CMS"))"

CMS_NO_VERIFY='Done: Fix the Stewardship Awards page layout
Type: cms
Deliverable type: bugfix
Context: https://facilitron.atlassian.net/browse/MCR-414
CMS: HubSpot
Edit URL: https://app.hubspot.com/pages/46442771/editor/216811382540/content'
[[ "$(rb_verdict "$CMS_NO_VERIFY")" == "medium: routable but thin" ]] \
  || fail "cms ticket without Verify URL → medium"
[[ "$(rb_missing "$CMS_NO_VERIFY")" == *"section:Verify URL"* ]] \
  || fail "cms ticket without public verification flags Verify URL"
pass "cms work requires separately openable edit and verification locations"

# --- rubric-version 4: research tickets and several repos (MD-3262) ------------
# Since rubric-version 5 a research ticket is a pilot ticket, graded at kickoff here
# (the first stage that requires Repo and Affected paths).
RESEARCH="$(pilot 'Done: A write-up comparing Flue and Pi Durable, with a recommendation
Type: engineering
Deliverable type: research
Stakeholder: Ian Kennedy
Engineer: Ian Kennedy
Context: https://facilitron.atlassian.net/wiki/x/FgD9BgE
Decision: Ian signs off
Intent: The team knows which framework the coordinator keeps
Repo: tron-coordinator, tron-coordinator-do
Acceptance criteria:
- AC1 the write-up compares crash recovery, streaming and approvals
- AC2 it recommends one framework')"
rb_deliverable_type_valid "$RESEARCH" engineering || fail "research is an engineering deliverable type"
rb_is_research "$RESEARCH" || fail "rb_is_research on a research ticket"
rb_is_research "${RESEARCH/research/pr}" && fail "rb_is_research is false for a pr ticket"
[[ "$(rb_verdict "$RESEARCH" 0 kickoff)" == "high: actionable" ]] || fail "research ticket without Affected paths should lint high (got: $(rb_verdict "$RESEARCH" 0 kickoff))"
[[ "$(rb_verdict "${RESEARCH/research/pr}" 0 kickoff)" == "medium: routable but thin" ]] || fail "a pr ticket still needs Affected paths"
[[ "$(rb_verdict "${RESEARCH/Repo: tron-coordinator, tron-coordinator-do/Repo: TBD}" 0 kickoff)" == "medium: routable but thin" ]] || fail "research still needs a Repo"
rb_is_research "${RESEARCH/research/  Research  }" || fail "research is case- and space-insensitive"
rb_is_research "${RESEARCH/Type: engineering/Type: design}" && fail "research is engineering only"
NOREPO="$(printf '%s\n' "$RESEARCH" | grep -v '^Repo:')"
[[ "$(rb_verdict "$NOREPO" 1 kickoff)" == "high: actionable" ]] || fail "a valid PREFIX satisfies Repo for research too"
pass "research: engineering deliverable with no Affected paths, still needs Repo"

repo() { rb_repo_valid "Repo: $1"; }
repo 'marketing-pages' || fail "one repo key"
repo 'tron-coordinator, tron-coordinator-do' || fail "comma-separated repos"
repo 'resolutionathens/tron-os,Facilitron/facilitron-ui' || fail "owner/repo entries"
repo 'marketing-pages (footer only)' || fail "a note after the key is allowed"
repo 'marketing-pages, TBD' && fail "a placeholder entry is invalid"
repo 'marketing-pages,' && fail "an empty entry is invalid"
repo 'see the epic!' && fail "free text is not a repo"
repo 'TBD' && fail "a placeholder Repo is invalid"
repo '*' && fail "a glob character is text, not a file pattern"
repo 'marketing-pages (footer, header), tron-os' || fail "a comma inside a note doesn't split an entry"
repo $'\tmarketing-pages ,  tron-os  ' || fail "surrounding whitespace is ignored"
repo 'marketing-pages — footer' && fail "free text after a key is invalid (put notes in parentheses)"
pass "Repo: one repo key or several, each validated"

# A PREFIX stands in for a missing Repo, not for a malformed one (MD-3268).
[[ "$(rb_verdict "${RESEARCH/Repo: tron-coordinator, tron-coordinator-do/Repo: marketing-pages, TBD}" 1 kickoff)" == "medium: routable but thin" ]] \
  || fail "a PREFIX doesn't excuse an invalid entry in an explicit Repo list"
[[ "$(rb_verdict "${RESEARCH/Repo: tron-coordinator, tron-coordinator-do/Repo: marketing-pages — footer}" 1 kickoff)" == "medium: routable but thin" ]] \
  || fail "a PREFIX doesn't excuse free text in Repo"
[[ "$(rb_verdict "${RESEARCH/Repo: tron-coordinator, tron-coordinator-do/Repo: TBD}" 1 kickoff)" == "high: actionable" ]] \
  || fail "a PREFIX still satisfies a placeholder Repo"
[[ "$(rb_verdict "$RESEARCH" 1 kickoff)" == "high: actionable" ]] || fail "a PREFIX with a valid Repo list stays high"
pass "PREFIX satisfies a missing Repo, but an explicit Repo is still validated"

# --- CLI (--file / stdin, JSON) ---------------------------------------------
command -v jq >/dev/null || { echo "  (skipping CLI JSON checks — jq not on PATH)"; echo "rubric smoke: $PASS checks passed"; exit 0; }

TMP="$(mktemp "${TMPDIR:-/tmp}/rubric-hi.XXXXXX")"
trap 'rm -f "$TMP"' EXIT
printf '%s\n' "$HIGHT" > "$TMP"
OUT="$(bash "$CLI" --file "$TMP" --stage kickoff)"
[[ "$(jq -r '.verdict' <<<"$OUT")" == "high: actionable" ]] || fail "CLI --file verdict"
[[ "$(jq -r '.type' <<<"$OUT")" == engineering ]] || fail "CLI --file type"
[[ "$(jq -r '.missing.spine|length' <<<"$OUT")" == 0 ]] || fail "CLI --file no spine gaps"
[[ "$(jq -r '[.template, .stage, .source] | join(",")' <<<"$OUT")" == "pilot,kickoff,file" ]] \
  || fail "CLI reports the pilot template, the stage and the source"
pass "CLI --file emits JSON with verdict/type/missing"

GATE_TICKET="${HIGHT/The footer shows the new logo on every page/bun run docs:check exits 0}"
GATE_OUT="$(printf '%s\n' "$GATE_TICKET" | bash "$CLI" --summary 'TRON-PLUGIN: swap logo')"
[[ "$(jq -r '.verdict' <<<"$GATE_OUT")" == "medium: routable but thin" ]] \
  || fail "command-result criterion should prevent a high verdict"
[[ "$(jq -r '.issues[0]' <<<"$GATE_OUT")" == *"State the verification in the description instead"* ]] \
  || fail "command-result criterion should give the author a remediation message"
pass "CLI reports command-result criteria and blocks a high verdict"

# stdin + summary prefix satisfying Repo
OUT2="$(printf '%s\n' "$NOREPO" | bash "$CLI" --summary 'TRON-PLUGIN: swap the logo' --stage kickoff)"
[[ "$(jq -r '.prefix_ok' <<<"$OUT2")" == true ]] || fail "CLI prefix_ok detection"
[[ "$(jq -r '.verdict' <<<"$OUT2")" == "high: actionable" ]] || fail "CLI prefix satisfies Repo"
pass "CLI stdin + --summary PREFIX satisfies Repo requirement"

# recognized prefix + an invalid second repo → Repo gap still reported (MD-3268)
BADREPO="${RESEARCH/Repo: tron-coordinator, tron-coordinator-do/Repo: marketing-pages, TBD}"
OUT_BR="$(printf '%s\n' "$BADREPO" | bash "$CLI" --summary 'PAGES: Port interfaces' --stage kickoff)"
[[ "$(jq -r '.prefix_ok' <<<"$OUT_BR")" == true ]] || fail "CLI prefix_ok for PAGES:"
[[ "$(jq -r '.verdict' <<<"$OUT_BR")" == "medium: routable but thin" ]] || fail "CLI: PREFIX + invalid Repo entry is not high"
[[ "$(jq -r '.missing.section | index("Repo")' <<<"$OUT_BR")" != "null" ]] || fail "CLI reports the invalid Repo as a section gap"
pass "CLI --summary PREFIX does not hide an invalid Repo entry"

# An empty Repo entry is caught through the CLI under the system bash 3.2, where
# rb_missing's `local IFS='|'` once made the `|` in the empty-entry regex literal (MD-3268).
for ENTRY in 'tron-os,' ',tron-os' 'tron-os,,marketing-pages'; do
  OUT_EE="$(printf '%s\n' "${RESEARCH/Repo: tron-coordinator, tron-coordinator-do/Repo: $ENTRY}" | /bin/bash "$CLI" --stage kickoff)"
  [[ "$(jq -r '.missing.section | index("Repo")' <<<"$OUT_EE")" != "null" ]] \
    || fail "CLI (/bin/bash): 'Repo: $ENTRY' reports a Repo gap"
done
pass "CLI under /bin/bash rejects empty Repo entries"

# a thin, real-world title-only ticket → none, with concrete gaps listed
OUT3="$(printf 'Make the banner pop\n' | bash "$CLI")"
[[ "$(jq -r '.verdict' <<<"$OUT3")" == "none: needs human direction" ]] || fail "thin ticket → none"
[[ "$(jq -r '.missing.spine | index("Done")' <<<"$OUT3")" != "null" ]] || fail "thin ticket flags missing Done"
pass "thin title-only ticket → none, missing Done flagged"

# --- CLI arg handling (deterministic failures) ------------------------------
rc=0; bash "$CLI" --key >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "--key with no value should exit 2 (got: $rc)"
rc=0; bash "$CLI" --summary >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "--summary with no value should exit 2 (got: $rc)"
rc=0; bash "$CLI" --key MD-1 --file /tmp/x >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "--key + --file should exit 2 (mutually exclusive) (got: $rc)"
rc=0; bash "$CLI" --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "unknown arg should exit 2 (got: $rc)"
pass "CLI arg handling: missing values, --key/--file exclusivity, unknown args exit 2"

# --- pilot template: every pilot type at every stage (MD-3405) ---------------
# product, engineering, data and spike are graded against pilot-template.md
# for their Jira stage. Each case builds a complete ticket for the type and stage
# (high), then takes away what that stage first requires, and checks that the
# lint names it.
# Does rb_missing name <line> exactly? (A grep -q on the pipe could SIGPIPE under pipefail.)
missing_has() { [ -n "$(rb_missing "$1" 0 "$2" | grep -xF -- "$3")" ]; }
drop_section() {   # $1 = text, $2 = section number: the text without that section
  printf '%s\n' "$1" | awk -v n="$2" '
    /^###?[[:space:]]*[0-9]\./ { h = $0; sub(/^#+[[:space:]]*/, "", h); skip = (substr(h, 1, 1) == n) }
    !skip { print }'
}
pilot_ticket() {   # $1 = type, $2 = stage
  local repo=""
  # A product ticket names no Repo or paths until the engineer's kickoff.
  if [ "$1" != product ] || [ "$(rb_stage_index "$2")" -ge 2 ]; then
    repo='Repo: marketing-pages
Affected paths: components/Footer.vue'
  fi
  pilot "${PILOT_HEAD/Type: engineering/Type: $1}
$repo
$ENG_ACS"
}
pilot_pids=()
for type in product engineering data spike; do
  (
  for st in created ready kickoff review; do
    T="$(pilot_ticket "$type" "$st")"
    [[ "$(rb_verdict "$T" 0 "$st")" == "high: actionable" ]] \
      || fail "complete $type ticket at $st → high (got: $(rb_verdict "$T" 0 "$st"); missing: $(rb_missing "$T" 0 "$st" | paste -sd, -))"
    case "$st" in
      created) T2="$(printf '%s\n' "$T" | grep -v '^Stakeholder:')"; want=spine:Stakeholder; v="low: needs enrichment" ;;
      ready)   T2="${T/Engineer: Ian Kennedy/Engineer: not yet assigned}"; want=section:Engineer; v="medium: routable but thin" ;;
      *)       T2="$(printf '%s\n' "$T" | grep -v '^Affected paths:')"; want="section:Affected paths"; v="medium: routable but thin" ;;
    esac
    [[ "$(rb_verdict "$T2" 0 "$st")" == "$v" ]] || fail "$type at $st without ${want#*:} → $v (got: $(rb_verdict "$T2" 0 "$st"))"
    missing_has "$T2" "$st" "$want" || fail "$type at $st names $want"
    # What the next stage requires isn't asked for yet.
    [ "$st" = created ] && { [[ "$(rb_verdict "${T/Engineer: Ian Kennedy/Engineer: not yet assigned}" 0 created)" == "high: actionable" ]] \
      || fail "$type: Engineer may be not yet assigned while created"; }
  done
  true
  ) &
  pilot_pids+=("$!")
done
pilot_failed=0
for pid in "${pilot_pids[@]}"; do
  wait "$pid" || pilot_failed=1
done
[ "$pilot_failed" -eq 0 ] || fail "pilot type and stage checks failed"
pass "each pilot type at each stage: complete → high, the stage's first requirement named when missing"

# Sections by type: each type needs its own sections from ready on, and only those.
for pair in "product 4" "engineering 4" "data 2" "spike 6"; do
  (
  type="${pair% *}"; n="${pair#* }"
  T="$(drop_section "$(pilot_ticket "$type" ready)" "$n")"
  [[ "$(rb_verdict "$T" 0 created)" == "high: actionable" ]] || fail "$type without section $n is fine while created"
  [[ "$(rb_verdict "$T" 0 ready)" == "medium: routable but thin" ]] || fail "$type needs section $n from ready"
  missing_has "$T" ready "section:section $n. $(rb_pilot_section_name "$n")" || fail "$type names section $n"
  ) & queue_case "$!"
done
wait_cases
for pair in "data 3" "data 4" "data 6" "spike 3" "spike 4"; do
  (
  type="${pair% *}"; n="${pair#* }"
  T="$(drop_section "$(pilot_ticket "$type" kickoff)" "$n")"
  [[ "$(rb_verdict "$T" 0 kickoff)" == "high: actionable" ]] || fail "$type doesn't need section $n (got: $(rb_missing "$T" 0 kickoff | paste -sd, -))"
  ) & queue_case "$!"
done
wait_cases
# A spike has a deliverable instead of criteria: no section 5 and no header ACs.
SPIKE="$(drop_section "$(pilot_ticket spike kickoff)" 5 | sed '/^Acceptance criteria:/d; /^- AC[0-9]/d')"
[[ "$(rb_verdict "$SPIKE" 0 kickoff)" == "high: actionable" ]] || fail "a spike needs no acceptance criteria"
# The change log is required once development starts (kickoff on), except for a spike.
for type in product engineering data; do
  [[ "$(rb_verdict "$(drop_section "$(pilot_ticket "$type" ready)" 7)" 0 ready)" == "high: actionable" ]] \
    || fail "$type needs no change log at ready"
  NOLOG="$(drop_section "$(pilot_ticket "$type" kickoff)" 7)"
  for st in kickoff review; do
    [[ "$(rb_verdict "$NOLOG" 0 "$st")" == "medium: routable but thin" ]] || fail "$type needs section 7 at $st"
    missing_has "$NOLOG" "$st" 'section:section 7. Change log' || fail "$type names section 7 at $st"
  done
done
[[ "$(rb_verdict "$(drop_section "$SPIKE" 7)" 0 review)" == "high: actionable" ]] || fail "a spike has no change log"
pass "sections by type: data 1 2 5, spike 1 2 6, the rest 1 to 6; the change log from kickoff"

# A numbered criterion that only asserts a command result is still a gate (Codex R1-1).
for ac in 'AC2 CI is green' 'AC2 npm test passes' 'AC2 bun run docs:check exits 0' 'AC2 the suite passes'; do
  G="${HIGHT/- AC2 The old logo file is no longer in the bundle/- $ac}"
  [[ "$(rb_command_gate_criteria "$(rb_pilot_header "$G")")" == "$ac" ]] || fail "numbered gate is flagged as written: $ac"
  for st in created kickoff; do
    [[ "$(rb_verdict "$G" 0 "$st")" == "medium: routable but thin" ]] || fail "numbered gate holds the ticket at medium at $st: $ac"
  done
done
[[ "$(rb_command_gate_criteria $'Acceptance criteria:\n- **AC1** CI is green')" == "**AC1** CI is green" ]] || fail "a bold AC number is stripped too"
[[ -z "$(rb_command_gate_criteria $'Acceptance criteria:\n- AC1 The npm test command reports a stale pointer')" ]] || fail "observable command behaviour stays valid when numbered"
pass "numbered command gates (AC1 CI is green) hold a pilot ticket at medium"

# From ready on: no Open decisions, two or more numbered criteria, and the same AC numbers in the header and section 5.
OPEN="${HIGHT/| Ian | Decided |/| Ian | Open |}"
[[ "$(rb_verdict "$OPEN" 0 created)" == "high: actionable" ]] || fail "an Open decision is fine while created"
[[ "$(rb_verdict "$OPEN" 0 ready)" == "medium: routable but thin" ]] || fail "an Open decision at ready → medium"
[[ "$(rb_missing "$OPEN" 0 ready)" == *'problem:Open decision at ready: "Keep the footer layout" (owner: Ian)'* ]] || fail "the Open decision is named"
ONE_AC="$(printf '%s\n' "$HIGHT" | grep -v '^- AC2 ')"
[[ "$(rb_verdict "$ONE_AC" 0 created)" == "high: actionable" ]] || fail "criteria aren't counted while created"
missing_has "$ONE_AC" ready 'section:Acceptance criteria' || fail "one criterion isn't enough from ready"
UNNUMBERED="${HIGHT/- AC1 /- }"; UNNUMBERED="${UNNUMBERED/- AC2 /- }"
missing_has "$UNNUMBERED" ready 'section:Acceptance criteria' || fail "criteria must be numbered AC1, AC2"
MISMATCH="$(printf '%s\n' "$HIGHT" | grep -v '^\*\*AC2\*\*')"
[[ "$(rb_missing "$MISMATCH" 0 ready)" == *"problem:Header ACs (AC1,AC2) don't match section 5 (AC1)"* ]] || fail "AC numbers must match section 5"
[[ "$(rb_verdict "$MISMATCH" 0 created)" == "high: actionable" ]] || fail "AC numbers aren't compared while created"
pass "from ready: Open decisions, unnumbered or single criteria and mismatched AC numbers hold a ticket at medium"

# A product ticket says what and why: no Repo or paths before kickoff, and code is a warning.
PROD="$(pilot_ticket product kickoff)"
[[ "$(rb_verdict "$PROD" 0 ready)" == "medium: routable but thin" ]] || fail "a product ticket with Repo at ready → medium"
[[ "$(rb_missing "$PROD" 0 ready)" == *"problem:Repo is the engineer's to fill at kickoff, not in a product ticket."* ]] || fail "product Repo named"
[[ "$(rb_verdict "$PROD" 0 kickoff)" == "high: actionable" ]] || fail "a product ticket takes Repo at kickoff"
CODE="$(pilot_ticket product created | sed 's/^Today: the footer shows the legacy mark\./Today: Footer.vue calls renderLogo()./')"
[[ "$(rb_verdict "$CODE" 0 created)" == "high: actionable" ]] || fail "a code warning doesn't lower the verdict"
[[ "$(rb_missing "$CODE" 0 created)" == *'warning:section 1 names code ("Footer.vue")'* ]] || fail "code in a product section is a warning"
[[ "$(rb_missing "$(pilot_ticket engineering created | sed 's/^Today: .*/Today: Footer.vue calls renderLogo()./')" 0 created)" != *warning:* ]] \
  || fail "an engineering ticket may name code"
pass "product tickets: Repo and paths are problems before kickoff, code in a section is a warning"

# #130's rule on fenced pilot criteria, at every stage.
for st in created ready kickoff review; do
  Q="${HIGHT/- AC2 The old logo file is no longer in the bundle/- AC2 Shouldn’t the old logo be gone?}"
  [[ "$(rb_verdict "$Q" 0 "$st")" == "medium: routable but thin" ]] || fail "a question criterion holds a pilot ticket at medium at $st"
  V="${HIGHT/- AC2 The old logo file is no longer in the bundle/- AC2 It works}"
  [[ "$(rb_verdict "$V" 0 "$st")" == "medium: routable but thin" ]] || fail "a vague criterion holds a pilot ticket at medium at $st"
done
QOUT="$(printf '%s\n' "$Q" | bash "$CLI" --stage ready)"
[[ "$(jq -r '.issues[0]' <<<"$QOUT")" == "Acceptance criterion is a question, not something to check: AC2 Shouldn’t the old logo be gone?. Keep the question for the reviewer, and state here one outcome a person or a browser test can check pass or fail." ]] \
  || fail "lint explains a pilot question criterion (got: $(jq -r '.issues[0]' <<<"$QOUT"))"
pass "a question or vague pilot criterion holds the ticket at medium at every stage"

# Stages from Jira statuses (pilot-template.md, "Stages").
for pair in "Backlog=created" "To Do=created" "Ready to Develop=ready" "In Progress=kickoff" \
            "In Development=kickoff" "Dev Review=review" "In Review=review" "QA=review" "Done=review" "Triage=created"; do
  [[ "$(rb_stage_for_status "${pair%=*}")" == "${pair#*=}" ]] || fail "status ${pair%=*} → ${pair#*=} (got: $(rb_stage_for_status "${pair%=*}"))"
done
[[ "$(printf '%s\n' "$OPEN" | bash "$CLI" --status 'Ready to Develop' | jq -r '[.stage, .verdict] | join(",")')" == "ready,medium: routable but thin" ]] \
  || fail "CLI --status maps to a stage"
rc=0; printf '%s\n' "$OPEN" | bash "$CLI" --stage soon >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "an unknown --stage exits 2 (got: $rc)"
DESIGN_OUT="$(printf 'Done: X\nType: design\nDeliverable type: figma\nContext: https://x.y\n' | bash "$CLI" --stage ready)"
[[ "$(jq -r '[.template, (.stage|tostring)] | join(",")' <<<"$DESIGN_OUT")" == "rubric,null" ]] || fail "design keeps the marker rubric, with no stage"
pass "Jira statuses map to stages; --stage and --status choose one; design has none"

# --key: the description, or the newest <KEY>-engineering.md attachment when there is one.
STUB="$(mktemp -d "${TMPDIR:-/tmp}/rubric-stub.XXXXXX")"
trap 'rm -rf "$TMP" "$STUB"' EXIT
cat > "$STUB/acli" <<'SH'
#!/usr/bin/env bash
cat "$RUBRIC_STUB_JSON"
SH
cat > "$STUB/curl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RUBRIC_STUB_DIR/curl.log"
case "$*" in *content/22*) cat "$RUBRIC_STUB_DIR/new.md" ;; *) cat "$RUBRIC_STUB_DIR/old.md" ;; esac
SH
chmod +x "$STUB/acli" "$STUB/curl"
printf '%s\n' "$HIGHT" > "$STUB/new.md"
printf 'Make the banner pop\n' > "$STUB/old.md"
jq -n '{fields: {summary: "UI: swap logo", status: {name: "In Progress"}, description: null, attachment: [
  {id: "11", filename: "MD-9-engineering.md", created: "2026-11-01T10:00:00.000+0000", content: "https://api.media.atl-paas.net/rest/api/3/attachment/content/11"},
  {id: "22", filename: "MD-9-engineering.md", created: "2026-11-02T10:00:00.000+0000", content: "https://api.media.atl-paas.net/rest/api/3/attachment/content/22"},
  {id: "33", filename: "notes.md", created: "2026-11-03T10:00:00.000+0000", content: "https://api.media.atl-paas.net/rest/api/3/attachment/content/33"}]}}' > "$STUB/brief.json"
KOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/brief.json" RUBRIC_STUB_DIR="$STUB" ATLASSIAN_EMAIL=a@b.c JIRA_API_TOKEN=t JIRA_BASE='' bash "$CLI" --key MD-9)"
[[ "$(jq -r '[.verdict, .stage, .source] | join(",")' <<<"$KOUT")" == "high: actionable,kickoff,attachment:MD-9-engineering.md" ]] \
  || fail "--key reads the newest brief at the status's stage (got: $(jq -c . <<<"$KOUT"))"
# MD-3420: the brief comes from the Jira site address, never the attachment's .content host.
CURL_LOG="$(cat "$STUB/curl.log")"
grep -F 'https://facilitron.atlassian.net/rest/api/3/attachment/content/22?redirect=false' <<<"$CURL_LOG" >/dev/null \
  || fail "--key downloads the newest brief from the Jira site address (got: $CURL_LOG)"
if grep -F 'atl-paas' <<<"$CURL_LOG" >/dev/null; then fail "--key never downloads from the attachment host"; fi
: > "$STUB/curl.log"
PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/brief.json" RUBRIC_STUB_DIR="$STUB" ATLASSIAN_EMAIL=a@b.c JIRA_API_TOKEN=t JIRA_BASE=https://y.atlassian.net bash "$CLI" --key MD-9 >/dev/null
grep -F 'https://y.atlassian.net/rest/api/3/attachment/content/22' "$STUB/curl.log" >/dev/null \
  || fail "--key honours JIRA_BASE for the brief (got: $(cat "$STUB/curl.log"))"
rc=0; PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/brief.json" RUBRIC_STUB_DIR="$STUB" ATLASSIAN_EMAIL='' JIRA_API_TOKEN='' bash "$CLI" --key MD-9 >/dev/null 2>&1 || rc=$?
[[ "$rc" == 4 ]] || fail "a brief without credentials exits 4 rather than grading the description (got: $rc)"
pass "--key grades the newest <KEY>-engineering.md brief at the Jira status's stage"

# --- bug template (rubric-version 6, MD-3431) ----------------------------------
# A bug follows QA's bug template: no metadata header, a "[FE|BE] Area > Page:
# symptom" title, and the fields of one variant, Bug (found on PROD) or Dev Bug
# (found on a PR, dev or stage).
BUG='PR: [add]   Test Branch: [add]   Branch: [add]

Environment: Prod

URL: https://www.facilitron.com/manager/organizations/org_pending_reservations/cisd75019

Role & account: Facility Admin · Coppell ISD

Browser / device (optional: browser / app + device / API): Chrome

Pre-conditions & test data:
- Settings or config: renter in an external rate category
- Example record(s): Reservation HM5KRGT5FJMY

Steps to reproduce:
1. Open RDP → Change Renter
2. Pick external renter
3. Recalculate: Yes

Actual: Modal element with ID "updateErrorModal" not found.

Expected: Rate Category (Reservation) updates to the renter'"'"'s category            Source: Admin Dashboard behavior

Evidence: FullStory at 2:00 and 2:37

--- Bug (found on PROD) ---

Reported by / customer / ticket: Rhonda, Coppell ISD, support ticket 4411

Impact (optional now, required before resolving): 3 districts cannot rebill reservations

Workaround (if it exists): N/A

Also on staging? Not checked'
BUG_TITLE='[FE] Site Manager > Pending: Facility column no longer shows the site'
DEVBUG='PR: [add]   Test Branch: [add]   Branch: [add]

Environment: PR

URL: https://facilitron-pr-1924.facilitron.com/manager/reservations/HM5KRGT5FJMY

Role & account: Facility Admin · Coppell ISD

Pre-conditions & test data:
- Example record(s): Reservation HM5KRGT5FJMY (the data may change)

Steps to reproduce:
1. Open the reservation
2. Select Cancel

Actual: The cancel fee is charged twice.

Expected: One cancel fee is charged. Source: SR-5059 AC2

Evidence: https://www.loom.com/share/abc

--- Dev Bug (found on PR / DEV / STAGE) ---

Found in (ticket / PR) + AC violated: SR-5059, PR 1924, AC2

Also on master / prod? No'
DEVBUG_TITLE='[BE] Reservations > Cancel: the cancel fee is charged twice'
bug_verdict() { rb_verdict "$1" 0 "${3:-created}" "$2"; }
bug_missing_has() { [ -n "$(rb_missing "$1" 0 "${4:-created}" "$2" | grep -xF -- "$3")" ]; }

for st in created ready kickoff review; do
  [[ "$(bug_verdict "$BUG" "$BUG_TITLE" "$st")" == "high: actionable" ]] \
    || fail "a complete Bug → high at $st (got: $(rb_missing "$BUG" 0 "$st" "$BUG_TITLE" | paste -sd, -))"
  [[ "$(bug_verdict "$DEVBUG" "$DEVBUG_TITLE" "$st")" == "high: actionable" ]] \
    || fail "a complete Dev Bug → high at $st (got: $(rb_missing "$DEVBUG" 0 "$st" "$DEVBUG_TITLE" | paste -sd, -))"
done
[[ "$(rb_type "$BUG")" == bug && "$(rb_type "$DEVBUG")" == bug ]] || fail "a bug with no Type: line is a bug"
[[ "$(rb_bug_variant "$BUG")" == bug && "$(rb_bug_variant "$DEVBUG")" == dev-bug ]] || fail "Environment gives the variant"
[[ -z "$(rb_pilot_header "$BUG" | grep -E '^(Done|Stakeholder|Engineer|Intent):')" ]] || fail "the Bug fixture has no metadata header"
[[ -z "$(rb_missing "$BUG" 0 ready "$BUG_TITLE" | grep -E 'Stakeholder|Engineer|Done|Intent')" ]] || fail "a bug is not asked for the pilot header"
pass "a Bug and a Dev Bug in QA's template, with no metadata header, grade high at every stage"

# What QA's template requires: steps, actual, an expected result with its source, and the title form.
for v in BUG DEVBUG; do
  (
  T="${!v}"; tv="${v}_TITLE"; TITLE="${!tv}"
  NOSTEPS="$(printf '%s\n' "$T" | sed '/^Steps to reproduce:/,/^$/d')"
  [[ "$(bug_verdict "$NOSTEPS" "$TITLE")" == "low: needs enrichment" ]] || fail "$v without steps → low"
  bug_missing_has "$NOSTEPS" "$TITLE" 'spine:Steps to reproduce' || fail "$v names the missing steps"
  EMPTYSTEPS="$(printf '%s\n' "$T" | sed '/^[0-9]\. /d; s/^Steps to reproduce:.*/Steps to reproduce:\
1./')"
  bug_missing_has "$EMPTYSTEPS" "$TITLE" 'spine:Steps to reproduce' || fail "$v: an unfilled '1.' is no step"
  NOACTUAL="$(printf '%s\n' "$T" | grep -v '^Actual:')"
  [[ "$(bug_verdict "$NOACTUAL" "$TITLE")" == "low: needs enrichment" ]] || fail "$v without actual → low"
  bug_missing_has "$NOACTUAL" "$TITLE" 'spine:Actual' || fail "$v names the missing actual"
  NOSOURCE="$(printf '%s\n' "$T" | sed -E '/^Expected:/s/[[:space:]]+Source:.*$//')"
  [[ "$(bug_verdict "$NOSOURCE" "$TITLE")" == "medium: routable but thin" ]] || fail "$v without an expected source → medium (got: $(rb_missing "$NOSOURCE" 0 created "$TITLE" | paste -sd, -))"
  bug_missing_has "$NOSOURCE" "$TITLE" 'section:Expected source' || fail "$v names the missing source"
  for bad in 'Site Manager > Pending : No longer displays the Site' '[BE] Confirmation page | RDP | User can be purchased twice' '[FE|BE] Area > Page: what'"'"'s wrong' '[FE] Pending: no Area'; do
    [[ "$(bug_verdict "$T" "$bad")" == "medium: routable but thin" ]] || fail "$v with the title '$bad' → medium"
  done
  [[ "$(rb_missing "$T" 0 created "Site Manager > Pending" )" == *'not in the form "[FE|BE] Area > Page: symptom"'* ]] || fail "$v explains the title form"
  bug_missing_has "$T" "" 'section:Title' || fail "$v with no title names it"
  [[ "$(bug_verdict "Title: $TITLE
$T" "")" == "high: actionable" ]] || fail "$v takes its title from a Title: line when there is no summary"
  for none in Environment URL Evidence; do
    bug_missing_has "$(printf '%s\n' "$T" | grep -v "^$none:")" "$TITLE" "section:$none" || fail "$v names a missing $none"
  done
  ) & queue_case "$!"
done
wait_cases
[[ "$(bug_verdict 'Role & account: Facility Admin
Pre-conditions & test data: none' "$BUG_TITLE")" == "none: needs human direction" ]] || fail "a bug with no steps, actual or expected → none"
pass "Bug and Dev Bug: no steps or actual → low, no expected source or a wrong title → medium"

# Expected TBD is fine when the PM who decides is named (QA's rule), never alone.
TBD="$(printf '%s\n' "$DEVBUG" | sed 's/^Expected: .*/Expected: TBD — @Olga Bronin/')"
[[ "$(bug_verdict "$TBD" "$DEVBUG_TITLE")" == "high: actionable" ]] || fail "Expected TBD with a named PM is accepted (got: $(rb_missing "$TBD" 0 created "$DEVBUG_TITLE" | paste -sd, -))"
[[ "$(rb_missing "$TBD" 0 created "$DEVBUG_TITLE")" == *"warning:Expected is TBD"* ]] || fail "Expected TBD warns to move it to Clarification"
TBD_ALONE="$(printf '%s\n' "$DEVBUG" | sed 's/^Expected: .*/Expected: TBD/')"
[[ "$(bug_verdict "$TBD_ALONE" "$DEVBUG_TITLE")" == "low: needs enrichment" ]] || fail "Expected TBD with no PM → low"
for stub in 'TBD — @<PM>' 'TBD — @PM' 'TBD @PM.' 'TBD — @ Olga' 'TBD — @pm' 'TBD — contact qa@example.com'; do
  T="$(printf '%s\n' "$DEVBUG" | sed "s/^Expected: .*/Expected: $stub/")"
  [[ "$(bug_verdict "$T" "$DEVBUG_TITLE")" == "low: needs enrichment" ]] || fail "Expected '$stub' names no PM → low"
done
[[ "$(bug_verdict "$(printf '%s\n' "$DEVBUG" | sed 's/^Expected: .*/Expected: TBD @PMcGuire/')" "$DEVBUG_TITLE")" == "high: actionable" ]] \
  || fail "a PM whose name starts with PM still counts"
# The template writes it with no colon: "Expected TBD — @PM".
NOCOLON="$(printf '%s\n' "$DEVBUG" | sed 's/^Expected: .*/Expected TBD — @Olga Bronin/')"
[[ "$(bug_verdict "$NOCOLON" "$DEVBUG_TITLE")" == "high: actionable" ]] || fail "'Expected TBD — @Olga Bronin' (no colon) is accepted (got: $(rb_missing "$NOCOLON" 0 created "$DEVBUG_TITLE" | paste -sd, -))"
[[ "$(bug_verdict "$(printf '%s\n' "$DEVBUG" | sed 's/^Expected: .*/Expected TBD/')" "$DEVBUG_TITLE")" == "low: needs enrichment" ]] || fail "'Expected TBD' (no colon, no PM) → low"
pass "Expected TBD with a named PM is accepted, alone it is not"

# The Jira issue type is the board the bug is on (the hint): a mismatch is a misfiled bug.
[[ "$(rb_verdict "$BUG" 0 created "$BUG_TITLE" dev-bug)" == "medium: routable but thin" ]] || fail "a production Bug filed as an SR Dev Bug → medium"
[[ "$(rb_missing "$BUG" 0 created "$BUG_TITLE" dev-bug)" == *"filed as a Dev Bug, but its description makes it a Bug, which belongs in BUGS as an Issue"* ]]   || fail "the misfiled Bug names BUGS"
[[ "$(rb_verdict "$DEVBUG" 0 created "$DEVBUG_TITLE" bug)" == "medium: routable but thin" ]] || fail "a Dev Bug filed as a BUGS Issue → medium"
[[ "$(rb_verdict "$BUG" 0 created "$BUG_TITLE" bug)" == "high: actionable" && "$(rb_verdict "$DEVBUG" 0 created "$DEVBUG_TITLE" dev-bug)" == "high: actionable" ]]   || fail "a bug on its own board stays high"
[[ "$(RB_BUG_PROJECT=MD rb_verdict "$DEVBUG" 0 created "$DEVBUG_TITLE" dev-bug)" == "medium: routable but thin" ]] || fail "a Dev Bug outside SR → medium"
[[ "$(RB_BUG_PROJECT=MD rb_missing "$DEVBUG" 0 created "$DEVBUG_TITLE" dev-bug)" == *"The ticket is in MD, but a Dev Bug belongs in SR as a Dev Bug"* ]] || fail "the Dev Bug outside SR names SR"
[[ "$(RB_BUG_PROJECT=SR rb_verdict "$BUG" 0 created "$BUG_TITLE" bug)" == "medium: routable but thin" ]] || fail "a BUGS Issue type outside BUGS → medium"
[[ "$(RB_BUG_PROJECT=SR rb_verdict "$DEVBUG" 0 created "$DEVBUG_TITLE" dev-bug)" == "high: actionable" && "$(RB_BUG_PROJECT=BUGS rb_verdict "$BUG" 0 created "$BUG_TITLE" bug)" == "high: actionable" ]] \
  || fail "a bug in its own project stays high"
pass "a bug filed on the other variant's board is held at medium"

# Each variant's own fields, and the rules that keep one variant per ticket.
bug_missing_has "$(printf '%s\n' "$BUG" | grep -v '^Reported by')" "$BUG_TITLE" 'section:Reported by' || fail "a Bug needs Reported by"
bug_missing_has "$(printf '%s\n' "$BUG" | grep -v '^Also on staging')" "$BUG_TITLE" 'section:Also on staging' || fail "a Bug needs Also on staging"
bug_missing_has "$(printf '%s\n' "$BUG" | sed 's/^Also on staging? .*/Also on staging? Y \/ N \/ Not checked/')" "$BUG_TITLE" 'section:Also on staging' \
  || fail "an unanswered Y / N / Not checked is no answer"
bug_missing_has "$(printf '%s\n' "$DEVBUG" | grep -v '^Found in')" "$DEVBUG_TITLE" 'section:Found in' || fail "a Dev Bug needs Found in"
bug_missing_has "$(printf '%s\n' "$DEVBUG" | grep -v '^Also on master')" "$DEVBUG_TITLE" 'section:Also on master / prod' || fail "a Dev Bug needs Also on master / prod"
NOIMPACT="$(printf '%s\n' "$BUG" | sed 's/^Impact (optional now, required before resolving): .*/Impact (optional now, required before resolving): N\/A/')"
[[ "$(bug_verdict "$NOIMPACT" "$BUG_TITLE" ready)" == "high: actionable" ]] || fail "Impact is optional before resolving"
bug_missing_has "$NOIMPACT" "$BUG_TITLE" 'section:Impact' review || fail "a Bug needs Impact before it is resolved"
[[ "$(rb_bug_stage_for_status Fixed)" == review && "$(rb_bug_stage_for_status 'Ready to Release')" == review && "$(rb_bug_stage_for_status Submitted)" == created ]] \
  || fail "Fixed and Ready to Release are a bug's review stage, Submitted is created"
CONFLICT="$(printf '%s\n' "$DEVBUG" | sed 's/^Environment: PR/Environment: Prod/')"
[[ "$(rb_missing "$CONFLICT" 0 created "$DEVBUG_TITLE")" == *'Environment "Prod" makes this a Bug, but it has the fields of a Dev Bug'* ]] \
  || fail "an Environment that disagrees with the variant's fields is named"
BOTH="$BUG
--- Dev Bug (found on PR / DEV / STAGE) ---
Found in (ticket / PR) + AC violated: SR-1"
[[ "$(rb_missing "$BOTH" 0 created "$BUG_TITLE")" == *"fields of both a Bug and a Dev Bug"* ]] || fail "both variants in one ticket is a problem"
EMPTY="$BUG
Frequency (optional):"
[[ "$(bug_verdict "$EMPTY" "$BUG_TITLE")" == "medium: routable but thin" ]] || fail "an empty optional line → medium"
[[ "$(rb_missing "$EMPTY" 0 created "$BUG_TITLE")" == *"problem:Frequency is empty. Fill it in with N/A or delete the line."* ]] || fail "the empty line is named"
pass "variant fields: Reported by, Also on staging and Impact (Bug); Found in, Also on master / prod (Dev Bug); one variant; no empty lines"

# A Type: bug ticket in the old pilot shape has no steps, so it no longer passes.
OLD_BUG="$(pilot_ticket engineering kickoff | sed 's/^Type: engineering/Type: bug/')"
[[ "$(rb_type "$OLD_BUG")" == bug ]] || fail "Type: bug is still a bug"
[[ "$(rb_verdict "$OLD_BUG" 0 kickoff "$BUG_TITLE")" != "high: actionable" ]] || fail "a pilot-shaped bug without QA's fields is not high"
# A typeless ticket with a single bug-like line is not taken for a bug.
[[ "$(rb_type $'Done: Ship it\nActual: nothing yet')" == "" ]] || fail "one bug field alone doesn't make a bug"
pass "a pilot-shaped Type: bug ticket fails QA's template; one stray field is not a bug"

BOUT="$(printf '%s\n' "$DEVBUG" | bash "$CLI" --summary "$DEVBUG_TITLE" --status 'Submitted')"
[[ "$(jq -r '[.verdict, .type, .template, .stage, .variant] | join(",")' <<<"$BOUT")" == "high: actionable,bug,bug,created,dev-bug" ]] \
  || fail "CLI grades a Dev Bug (got: $(jq -c . <<<"$BOUT"))"
BOUT="$(printf '%s\n' "$BUG" | grep -v '^Actual:' | bash "$CLI" --summary "$BUG_TITLE")"
[[ "$(jq -r '[.verdict, (.missing.spine | join("+")), .variant] | join(",")' <<<"$BOUT")" == "low: needs enrichment,Actual,bug" ]] \
  || fail "CLI names a Bug's missing actual (got: $(jq -c . <<<"$BOUT"))"
pass "CLI reports a bug's verdict, template, stage and variant"

# --key: the Jira issue type makes a ticket a bug even before it has the fields.
jq -n '{fields: {summary: "Bug in the pending list", status: {name: "Submitted"}, issuetype: {name: "Issue"}, description: null, attachment: []}}' > "$STUB/issue.json"
KBOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/issue.json" bash "$CLI" --key BUGS-1)"
[[ "$(jq -r '[.verdict, .template, .variant, .stage] | join(",")' <<<"$KBOUT")" == "none: needs human direction,bug,bug,created" ]] \
  || fail "--key grades an empty BUGS Issue as a Bug (got: $(jq -c . <<<"$KBOUT"))"
# A Story written with bug fields stays a Story: the issue type decides for a live ticket.
jq -n --arg d "$DEVBUG" '{fields: {summary: "Improve the card fields", status: {name: "Backlog"}, issuetype: {name: "Story"},
  description: {type: "doc", version: 1, content: ($d | split("\n") | map(select(length > 0) | {type: "paragraph", content: [{type: "text", text: .}]}))}, attachment: []}}' > "$STUB/story.json"
KSOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/story.json" bash "$CLI" --key SR-3)"
[[ "$(jq -r '[.template, .type, .verdict] | join(",")' <<<"$KSOUT")" == "rubric,,none: needs human direction" ]] \
  || fail "--key keeps a Story with bug fields on the marker rubric (got: $(jq -c . <<<"$KSOUT"))"
pass "--key takes a bug's variant from its Jira issue type, and grades no other issue type as a bug"

# --- ADF round-trip (the contract that ties create-ticket to the --key path) -
# create-ticket writes the marker block as a fenced code block precisely so it
# survives md-to-adf (ordinary lines collapse to a space-joined paragraph and
# bare URLs split off their Key:). Guard on node + the converter being present.
# md-to-adf lazy-installs markdown-to-adf on first run; the test never lets it (MD-3398:
# no network from Layer 1). Without the installed dependency this check is skipped and
# the whole test reports SKIP (exit 77) once the other checks have run.
ADF="$HERE/../md-to-adf/md-to-adf.mjs"
ADF_SKIPPED=""
if [ ! -d "$HERE/../md-to-adf/node_modules/markdown-to-adf" ]; then
  ADF_SKIPPED="tools/md-to-adf/node_modules/markdown-to-adf is not installed (run: cd tools/md-to-adf && npm ci)"
elif ! node -e 0 >/dev/null 2>&1 || [ ! -f "$ADF" ]; then
  ADF_SKIPPED="node or md-to-adf.mjs unavailable"
fi
if [ -z "$ADF_SKIPPED" ]; then
  RT="$(mktemp "${TMPDIR:-/tmp}/rubric-rt.XXXXXX")"
  trap 'rm -rf "$TMP" "$STUB" "$RT"' EXIT
  # A product ticket's whole pilot brief is its description (pilot-template.md,
  # "Where it lives"), so it must survive md-to-adf and come back through --key
  # with its fenced header, ## sections and table rows.
  pilot_ticket product ready | sed 's#^Context: .*#Context: https://figma.com/file/abc?node-id=1:2#' > "$RT"
  node "$ADF" < "$RT" 2>/dev/null \
    | jq '{fields: {summary: "Swap the logo", status: {name: "Ready to Develop"}, description: ., attachment: []}}' > "$STUB/desc.json"
  EXTRACT="$(jq -r '[.fields.description | .. | objects | select(.type=="text") | .text] | join("\n")' "$STUB/desc.json")"
  printf '%s\n' "$EXTRACT" | grep -qE '^Context: https://figma\.com/file/abc' \
    || fail "ADF round-trip: Context URL should stay on its marker line"
  printf '%s\n' "$EXTRACT" | grep -qE '^Intent: Visitors recognise the current BAS brand' \
    || fail "ADF round-trip: Intent should stay on its marker line"
  ROUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/desc.json" bash "$CLI" --key MD-8)"
  [[ "$(jq -r '[.verdict, .stage, .source] | join(",")' <<<"$ROUT")" == "high: actionable,ready,description" ]] \
    || fail "ADF round-trip: a pilot description should lint high at ready (got: $(jq -c . <<<"$ROUT"))"
  OPEN_RT="$(sed 's/| Ian | Decided |/| Ian | Open |/' "$RT")"
  printf '%s\n' "$OPEN_RT" | node "$ADF" 2>/dev/null \
    | jq '{fields: {summary: "Swap the logo", status: {name: "Ready to Develop"}, description: ., attachment: []}}' > "$STUB/desc.json"
  ROUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/desc.json" bash "$CLI" --key MD-8)"
  [[ "$(jq -r '.issues | join("\n")' <<<"$ROUT")" == *'Open decision at ready: "Keep the footer layout"'* ]] \
    || fail "ADF round-trip: section 6's table survives, so an Open decision is found"
  pass "ADF round-trip: a pilot description survives md-to-adf and --key grades it at its stage"

  # MD-3431: the PR, Test Branch and Branch line becomes three colored panels (note,
  # info, success) at the top, and --key still reads the fields from them.
  pilot_ticket product ready | node "$ADF" 2>/dev/null > "$STUB/panels.json"
  [[ "$(jq -r '[.content[] | select(.type == "panel") | .attrs.panelType] | join(",")' "$STUB/panels.json")" == "note,info,success" ]] \
    || fail "ADF: the PR line becomes note, info and success panels"
  [[ "$(jq -r '[.content[] | select(.type == "panel") | .content[0].content[0] | select(.marks[0].type == "strong") | .text] | join(",")' "$STUB/panels.json")" == "PR:,Test Branch:,Branch:" ]] \
    || fail "ADF: each panel starts with its bold label"
  # A bug's description round-trips too, panels and all, and --key grades it with its
  # summary as the title and its issue type as the variant.
  for pair in "BUG Issue bug BUGS-2" "DEVBUG Dev%20Bug dev-bug SR-2"; do
    set -- $pair; v="$1"; it="${2//%20/ }"; want="$3"; key="$4"; tv="${v}_TITLE"
    printf '%s\n' "${!v}" | node "$ADF" 2>/dev/null \
      | jq --arg s "${!tv}" --arg it "$it" '{fields: {summary: $s, status: {name: "Submitted"}, issuetype: {name: $it}, description: ., attachment: []}}' > "$STUB/bug.json"
    [[ "$(jq -r '[.fields.description.content[] | select(.type == "panel")] | length' "$STUB/bug.json")" == 3 ]] || fail "ADF: $v has its three panels"
    BROUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/bug.json" bash "$CLI" --key "$key")"
    [[ "$(jq -r '[.verdict, .template, .stage, .variant] | join(",")' <<<"$BROUT")" == "high: actionable,bug,created,$want" ]] \
      || fail "ADF round-trip: $v lints high through --key (got: $(jq -c . <<<"$BROUT"))"
  done
  # Jira stores a tagged PM as a mention node and a pasted link as an inlineCard; both
  # are read back as text.
  jq --arg t "$DEVBUG_TITLE" '(.fields.description.content) |= map(
      if (.content[0].text? // "" | startswith("Expected:")) then .content = [{type: "text", text: "Expected: TBD — "}, {type: "mention", attrs: {id: "1", text: "@Olga Bronin"}}]
      elif (.content[0].text? // "" | startswith("URL:")) then .content = [{type: "text", text: "URL: "}, {type: "inlineCard", attrs: {url: "https://facilitron-pr-1924.facilitron.com/x"}}]
      else . end) | .fields.summary = $t' "$STUB/bug.json" > "$STUB/mention.json"
  MOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/mention.json" bash "$CLI" --key SR-4)"
  [[ "$(jq -r '[.verdict, (.issues | join(";"))] | join(",")' <<<"$MOUT")" == "high: actionable,Warning: Expected is TBD. Move the ticket to Clarification and tag the PM, rather than guess." ]] \
    || fail "--key reads a Jira mention and a smart link (got: $(jq -c . <<<"$MOUT"))"
  # A Dev Bug outside SR is misfiled even though its issue type is right.
  MPOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/bug.json" bash "$CLI" --key MD-9)"
  [[ "$(jq -r '.verdict' <<<"$MPOUT")" == "medium: routable but thin" ]] || fail "--key holds a Dev Bug in MD at medium (got: $(jq -c . <<<"$MPOUT"))"
  # An old MD key that Jira resolves to the bug's current SR key is on its board.
  jq '.key = "SR-9"' "$STUB/bug.json" > "$STUB/moved.json"
  MVOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/moved.json" bash "$CLI" --key MD-9)"
  [[ "$(jq -r '.verdict' <<<"$MVOUT")" == "high: actionable" ]] || fail "--key takes the project from the key Jira returns (got: $(jq -c . <<<"$MVOUT"))"
  # A screenshot pasted under Evidence: is a media node: it is evidence.
  jq --arg t "$DEVBUG_TITLE" '(.fields.description.content) |= (map(
      if (.content[0].text? // "" | startswith("Evidence:")) then [{type: "paragraph", content: [{type: "text", text: "Evidence:"}]},
        {type: "mediaSingle", attrs: {layout: "center"}, content: [{type: "media", attrs: {type: "file", id: "abc-123", collection: "x"}}]}]
      else [.] end) | add) | .fields.summary = $t' "$STUB/bug.json" > "$STUB/media.json"
  [[ "$(jq '[.. | objects | select(.type == "media")] | length' "$STUB/media.json")" == 1 ]] || fail "the media fixture has its screenshot"
  MDOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/media.json" bash "$CLI" --key SR-5)"
  [[ "$(jq -r '[.verdict, (.missing.section | join("+"))] | join(",")' <<<"$MDOUT")" == "high: actionable," ]] \
    || fail "--key counts a pasted screenshot as Evidence (got: $(jq -c . <<<"$MDOUT"))"
  jq '(.fields.description.content) |= map(select((.type == "mediaSingle") | not))' "$STUB/media.json" > "$STUB/nomedia.json"
  NMOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/nomedia.json" bash "$CLI" --key SR-5)"
  [[ "$(jq -r '.missing.section | index("Evidence")' <<<"$NMOUT")" != null ]] || fail "--key still reports an empty Evidence (got: $(jq -c . <<<"$NMOUT"))"
  # The Jira issue type is the board: a bug whose description names the other variant is misfiled.
  jq '.fields.issuetype.name = "Issue"' "$STUB/media.json" > "$STUB/misfiled.json"
  MFOUT="$(PATH="$STUB:$PATH" RUBRIC_STUB_JSON="$STUB/misfiled.json" bash "$CLI" --key BUGS-6)"
  [[ "$(jq -r '[.verdict, .variant] | join(",")' <<<"$MFOUT")" == "medium: routable but thin,dev-bug" ]] \
    || fail "--key holds a Dev Bug filed as a BUGS Issue at medium (got: $(jq -c . <<<"$MFOUT"))"
  [[ "$(jq -r '.issues | join(";")' <<<"$MFOUT")" == *"filed as a Bug, but its description makes it a Dev Bug, which belongs in SR as a Dev Bug"* ]] \
    || fail "--key names the misfiled board (got: $(jq -c .issues <<<"$MFOUT"))"
  pass "ADF: the PR line becomes three panels, and a Bug and a Dev Bug round-trip through --key"
fi

echo "rubric smoke: $PASS checks passed"
if [ -n "$ADF_SKIPPED" ]; then
  echo "SKIP: ADF round-trip check — $ADF_SKIPPED"
  exit 77
fi
