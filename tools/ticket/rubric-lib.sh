#!/usr/bin/env bash
# rubric-lib.sh — pure, offline-testable primitives for the ticket rubric
# (tools/ticket/ticket-rubric.md). Sourced, not executed:
#
#   source "$CLAUDE_PLUGIN_ROOT/tools/ticket/rubric-lib.sh"
#
# This is the executable form of the rubric spec. It parses the machine-readable
# `Key: value` markers out of a ticket description (plain text) and computes the
# same verdict Scout triage reports, so tron:create-ticket and tron:ticket-lint
# (and, on the SCOUT side, triage) all score a ticket identically. If you change
# a marker key or the verdict ladder here, change ticket-rubric.md and the SCOUT
# fixtures in lockstep — and update test-rubric-lint.sh. rubric-version: 6.
# Since version 5 the pilot types (product, engineering, data, spike) are graded
# against pilot-template.md by the rb_pilot_* functions below. Since version 6 a
# bug follows QA's bug template instead (pilot-template.md, "Bug tickets"), graded
# by the rb_bug_* functions.

# --- marker presence ---------------------------------------------------------

# Echo the raw value of the first `Key:` marker in <text>. Keys match at line
# start, case-insensitively; the value is everything after the FIRST colon, so
# URL values (https://…) survive intact. Empty output when absent.
rb_marker_value() {
  local text="$1" key="$2" line value restore=0
  shopt -q nocasematch || { shopt -s nocasematch; restore=1; }
  while IFS= read -r line; do
    if [[ "$line" =~ ^[[:space:]]*${key}: ]]; then
      value="${line#*:}"
      value="${value#"${value%%[![:space:]]*}"}"
      printf '%s\n' "$value"
      break
    fi
  done <<< "$text"
  [ "$restore" -eq 0 ] || shopt -u nocasematch
  return 0
}

# Is a value "real" (a genuine answer, not blank or a bare placeholder)?
# Placeholders (TBD, TODO, ???, -, n/a) and <bracketed> stubs count as empty:
# "present but empty" is a gap, not a pass. Returns 0 real, 1 empty/placeholder.
rb_value_is_real() {
  local v="$1"
  case "$v" in
    *$'\n'*) v="$(printf '%s' "$v" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')" ;;
    *) v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}" ;;
  esac
  [ -n "$v" ] || return 1
  case "$v" in '<'*'>') return 1 ;; esac   # <placeholder>
  case "$v" in [Tt][Bb][Dd]|[Tt][Oo][Dd][Oo]|'???'|'-'|[Nn]/[Aa]|[Nn][Aa]) return 1 ;; esac
  return 0
}

# Is marker <key> present AND filled in <text>? Returns 0 present, 1 missing.
rb_marker_present() {
  rb_value_is_real "$(rb_marker_value "$1" "$2")"
}

# A list-introducing marker (e.g. `Acceptance criteria:`) counts as present when
# it has an inline value OR its header line is followed by a bullet. Returns 0/1.
rb_list_marker_present() {
  local text="$1" key="$2" n first
  rb_marker_present "$text" "$key" && return 0
  n="$(printf '%s\n' "$text" | grep -inE "^[[:space:]]*${key}:[[:space:]]*$" | head -1 | cut -d: -f1)"
  [ -n "$n" ] || return 1
  first="$(printf '%s\n' "$text" | tail -n +"$((n+1))" | grep -vE '^[[:space:]]*$' | head -1)"
  [[ "$first" =~ ^[[:space:]]*[-*][[:space:]] ]]
}

# Echo each acceptance-criteria bullet (or an inline criterion), one per line.
rb_acceptance_criteria_lines() {
  local text="$1"
  printf '%s\n' "$text" | awk '
    BEGIN { active = 0 }
    tolower($0) ~ /^[[:space:]]*acceptance criteria:[[:space:]]*$/ { active = 1; next }
    active && /^[[:space:]]*$/ { next }
    active && /^[[:space:]]*[-*][[:space:]]/ {
      sub(/^[[:space:]]*[-*][[:space:]]*/, "")
      print
      next
    }
    active { exit }
  '
  local inline
  inline="$(rb_marker_value "$text" "Acceptance criteria")"
  [ -n "$inline" ] && printf '%s\n' "$inline"
}

# Echo acceptance criteria that are only process gates, not reviewable outcomes.
# A named command is fine when it describes observable behaviour; only a criterion
# whose whole content says that a command/suite/CI succeeded is rejected.
rb_command_gate_criteria() {
  local criterion lower command_passes
  while IFS= read -r criterion; do
    [ -n "$criterion" ] || continue
    # A pilot criterion's number (`AC1 CI is green`, `**AC2** npm test passes`) is not
    # part of what it asserts (MD-3405); the criterion is still reported as written.
    lower="$(printf '%s' "$criterion" | tr '[:upper:]' '[:lower:]' \
      | sed -E 's/^[[:space:]]*(\*+[[:space:]]*)?ac[0-9]+(\*+)?[[:space:]]+//')"
    command_passes=1
    case "$lower" in
      bun\ *|npm\ *|pnpm\ *|yarn\ *|npx\ *|node\ *|make\ *|just\ *|cargo\ *|go\ *|pytest\ *|rspec\ *|bundle\ *|gradle\ *|mvn\ *)
        case "$lower" in
          *\ passes|*\ passes.|*\ succeeds|*\ succeeds.) command_passes=0 ;;
        esac ;;
    esac
    if [[ "$lower" =~ ^.+[[:space:]]exits?([[:space:]]+with)?([[:space:]]+(an?[[:space:]]+)?)?(code[[:space:]]*)?0[.!]?$ ]] \
      || [[ "$lower" =~ ^.+[[:space:]]returns?([[:space:]]+with)?([[:space:]]+(an?[[:space:]]+)?)?(code[[:space:]]*)?0[.!]?$ ]] \
      || [[ "$lower" =~ ^(the[[:space:]]+)?(test[[:space:]]+)?suite[[:space:]]+passes[.!]?$ ]] \
      || [[ "$lower" =~ ^(the[[:space:]]+)?(test[[:space:]]+)?suite[[:space:]]+succeeds[.!]?$ ]] \
      || [[ "$lower" =~ ^ci([[:space:]]+build)?[[:space:]]+(is[[:space:]]+)?green[.!]?$ ]] \
      || [[ "$lower" =~ ^ci([[:space:]]+build)?[[:space:]]+(is[[:space:]]+)?passing[.!]?$ ]] \
      || [[ "$lower" =~ ^ci([[:space:]]+build)?[[:space:]]+passes[.!]?$ ]] \
      || [[ "$lower" =~ ^ci([[:space:]]+build)?[[:space:]]+succeeds[.!]?$ ]] \
      || [ "$command_passes" -eq 0 ]; then
      printf '%s\n' "$criterion"
    fi
  done < <(rb_acceptance_criteria_lines "$1")
}

# --- checkable outcomes (SR-6176) -------------------------------------------
# An acceptance criterion names one thing a person or a browser test can check pass
# or fail (an address, a text, an element's state, a response). A question ("shouldn't
# all staging pages be https?") or a word that checks nothing ("it works", "as
# expected") is not one: agents went round after round of review trying to meet such
# criteria. Quoted copy (“Need help?” or "Need help?") is what a page says, never the criterion asking,
# so it is masked before reading. Baton mirrors these rules in
# lib/ticket-rules/rubric.ts; keep the two in lockstep.
#
# rb_text_kind reads stdin, one criterion or value per line, and echoes per line:
#   question   it asks (ends with "?", or opens the way a question does)
#   vague      its outcome names nothing to check
#   ends-q     (with --ends-question) only whether it ends with a question mark
#   (empty)    a checkable statement
# perl -CSD reads and writes UTF-8 whatever the locale, so curly quotes match on
# macOS bash 3.2 and BSD tools.
rb_text_kind() {
  local mode="${1:-}"
  perl -CSD -ne '
    my $mode = "'"$mode"'";
    chomp;
    my $s = $_;
    $s =~ s/^\s*AC\d+\s+//;
    sub flat {
      my $t = shift;
      $t =~ s/\x{201C}[^\x{201D}]*\x{201D}/\x{201C}\x{2026}\x{201D}/g;
      $t =~ s/"[^"]*"/"\x{2026}"/g;
      $t =~ s/\s+/ /g;
      $t =~ s/^\s+|\s+$//g;
      return $t;
    }
    sub asks {
      my $t = flat(shift);
      $t =~ s/[\x{201D}"\x{2019}\x27)\]]+$//;
      return 1 if $t =~ /\?$/;
      return 1 if $t =~ /^(why|how come|what if|shouldn[\x{2019}\x27]?t|wouldn[\x{2019}\x27]?t|couldn[\x{2019}\x27]?t|isn[\x{2019}\x27]?t it|aren[\x{2019}\x27]?t (they|these|those))\b/i;
      return 1 if $t =~ /^(is|are|was|were|does|do|did|can|could|should|would|will|has|have)\s+(the|this|that|these|those|it|there|we|you|they|all|any|every|our|my)\b/i;
      return 0;
    }
    if ($mode eq "--ends-question") {
      print((flat($s) =~ /\?[\x{201D}"\x{2019}\x27)\]]*$/) ? "ends-q\n" : "\n");
      next;
    }
    my $m = flat($s);
    my $o = index($m, ": ") >= 0 ? substr($m, rindex($m, ": ") + 2) : $m;
    my $vague = qr/^(it |this |that )?(works?|is fixed|gets fixed|is better|is improved|behaves (correctly|as expected)|as expected|looks (good|right|fine)|should work|is correct|n\/?a|tbd|none yet\b.*)[.!]?$/i;
    if (asks($m) || asks($o)) { print "question\n" }
    elsif ($o =~ $vague || $m =~ $vague) { print "vague\n" }
    else { print "\n" }
  '
}

# Does a single value end with a question mark (quoted copy aside)? Returns 0 yes, 1 no.
rb_ends_question() {
  [ "$(printf '%s\n' "$1" | rb_text_kind --ends-question)" = ends-q ]
}

# Echo `question<TAB>criterion` or `vague<TAB>criterion` for each acceptance
# criterion that names nothing to check. A command gate is reported by
# rb_command_gate_criteria instead, never twice.
rb_uncheckable_criteria() {
  local criterion kind gates
  gates="$(rb_command_gate_criteria "$1")"
  while IFS= read -r criterion; do
    [ -n "$criterion" ] || continue
    if [ -n "$gates" ] && printf '%s\n' "$gates" | grep -qxF -- "$criterion"; then continue; fi
    kind="$(printf '%s\n' "$criterion" | rb_text_kind)"
    if [ -n "$kind" ]; then printf '%s\t%s\n' "$kind" "$criterion"; fi
  done < <(rb_acceptance_criteria_lines "$1")
}

# Acceptance criteria are valid when present, none is a command-result gate, and
# each names an outcome someone can check.
rb_acceptance_criteria_valid() {
  rb_list_marker_present "$1" "Acceptance criteria" || return 1
  [ -z "$(rb_command_gate_criteria "$1")" ] || return 1
  [ -z "$(rb_uncheckable_criteria "$1")" ]
}

# `Repo:` names one repository or several, comma-separated (rubric-version 4). Each
# entry must be a repo key (`marketing-pages`) or `owner/repo`, optionally followed by a
# note in parentheses (`marketing-pages (footer only)`). Returns 0 valid, 1 invalid.
rb_repo_valid() {
  local value item key items
  # Held in a variable: rb_missing calls this under `local IFS='|'`, and bash 3.2 then
  # treats an unquoted `|` in an inline regex as a literal character (MD-3268).
  local empty_entry='(^|,)[[:space:]]*(,|$)'
  value="$(rb_marker_value "$1" "Repo")"
  rb_value_is_real "$value" || return 1
  # Notes come out first, so a comma inside one doesn't split an entry.
  value="$(printf '%s' "$value" | sed -E 's/\([^)]*\)//g')"
  # A split on commas drops a trailing empty entry, so empty entries are caught first.
  [[ "$value" =~ $empty_entry ]] && return 1
  # read -ra splits without filename expansion: a `*` in a value is text, not a glob.
  IFS=',' read -ra items <<< "$value"
  for item in "${items[@]}"; do
    key="$(printf '%s' "$item" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    rb_value_is_real "$key" || return 1
    [[ "$key" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)?$ ]] || return 1
  done
  return 0
}

# Presence check for any rubric marker, dispatching the list-style ones.
rb_present() {
  case "$2" in
    "Acceptance criteria") rb_acceptance_criteria_valid "$1" ;;
    Repo)                  rb_repo_valid "$1" ;;
    # A question is not a finished outcome or an intended one (SR-6176).
    Done|Intent)           rb_marker_present "$1" "$2" && ! rb_ends_question "$(rb_marker_value "$1" "$2")" ;;
    *)                     rb_marker_present "$1" "$2" ;;
  esac
}

# Is this a research ticket: engineering work with no pull request expected
# (`Deliverable type: research`, rubric-version 4)? Returns 0 yes, 1 no.
rb_is_research() {
  [ "$(rb_type "$1")" = engineering ] || return 1
  [ "$(rb_marker_value "$1" "Deliverable type" | tr '[:upper:]' '[:lower:]' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')" = research ]
}

# --- work type ---------------------------------------------------------------

# Echo the normalized Type: value (the pilot types product|engineering|data|spike,
# bug, or the marker-rubric types design|content|campaign-asset|cms), or empty. A bug
# in QA's template has no Type: line, so a ticket without one that has the bug
# template's fields is a bug too, unless RB_BUG_SHAPE=0: rubric-lint.sh sets that for
# a live ticket whose Jira issue type is not a bug type (a Story written with "Steps
# to reproduce" is still a Story).
rb_type() {
  local v; v="$(rb_marker_value "$1" "Type")"
  v="${v%%[!a-zA-Z-]*}"
  case "$v" in
    [Ee][Nn][Gg][Ii][Nn][Ee][Ee][Rr][Ii][Nn][Gg]|[Ee][Nn][Gg]) echo engineering ;;
    [Pp][Rr][Oo][Dd][Uu][Cc][Tt]) echo product ;;
    [Bb][Uu][Gg]) echo bug ;;
    [Dd][Aa][Tt][Aa]) echo data ;;
    [Ss][Pp][Ii][Kk][Ee]) echo spike ;;
    [Dd][Ee][Ss][Ii][Gg][Nn]) echo design ;;
    [Cc][Oo][Nn][Tt][Ee][Nn][Tt]) echo content ;;
    [Cc][Aa][Mm][Pp][Aa][Ii][Gg][Nn]-[Aa][Ss][Ss][Ee][Tt]) echo campaign-asset ;;
    [Cc][Mm][Ss]) echo cms ;;
    *)
      if [ "${RB_BUG_SHAPE:-1}" = 1 ] && [ -z "$(rb_marker_value "$1" "Type")" ] && rb_bug_shape "$1"; then echo bug; else echo ""; fi ;;
  esac
}

# Echo the pipe-delimited allowed Deliverable type values for a Type.
rb_deliverable_types() {
  case "$1" in
    engineering)    echo "pr|page|bugfix|config|script|research" ;;
    design)         echo "figma|image|pdf|brand-asset" ;;
    content)        echo "news|guide|toolkit|case-study|pdf" ;;
    campaign-asset) echo "image|pdf|print|merch|collateral" ;;
    cms)            echo "page-edit|bugfix|content-update" ;;
    *)              echo "" ;;
  esac
}

# Does Deliverable type contain an allowed value for the normalized Type?
# Matching is case-insensitive but otherwise exact. Returns 0 valid, 1 invalid.
rb_deliverable_type_valid() {
  local text="$1" type="$2" value allowed item
  value="$(rb_marker_value "$text" "Deliverable type" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  rb_value_is_real "$value" || return 1
  allowed="$(rb_deliverable_types "$type")"
  [ -n "$allowed" ] || return 1
  local IFS='|'
  for item in $allowed; do
    [ "$value" = "$item" ] && return 0
  done
  return 1
}

# Echo the pipe-delimited required section markers for a Type. Empty for none.
# Keep in lockstep with the work-type tables in ticket-rubric.md.
rb_section_markers() {
  case "$1" in
    engineering) echo "Repo|Acceptance criteria|Affected paths" ;;
    design)      echo "Figma|Format|Brand refs|Lands" ;;
    content)     echo "Destination|Format|SEO target|Draft" ;;
    campaign-asset) echo "Campaign|Asset|Format|Lands" ;;
    cms)         echo "CMS|Edit URL|Verify URL" ;;
    *)           echo "" ;;
  esac
}

# Echo markers whose values resolve to openable work or verification targets.
# Downstream locatability fail-safes may consume this set.
rb_resolvable_locator_markers() {
  echo "Figma|Draft|Edit URL|Verify URL"
}

# Echo placement-only context. These markers route work but do not guarantee
# anything openable, so they must not clear a locatability fail-safe.
rb_placement_context_markers() {
  echo "Campaign|Lands|Destination"
}

# --- pilot template (rubric-version 5, MD-3405) ------------------------------
# product, engineering, data and spike tickets are graded against the pilot
# template (pilot-template.md): a fenced metadata header, then numbered sections
# 1 to 7, with the fields each Jira stage requires. Baton's lib/ticket-rules/pilot.ts
# mirrors these rules (SR-6185); keep the two in lockstep.

# Is <type> one of the pilot template's types? Returns 0 yes, 1 no.
rb_is_pilot_type() {
  case "$1" in product|engineering|data|spike) return 0 ;; esac
  return 1
}

# Echo the pilot stage for a Jira status: created|ready|kickoff|review. Anything
# unrecognised counts as just created.
rb_stage_for_status() {
  local s; s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  # Held in variables: bash 3.2 reads an inline `|` literally under a caller's IFS='|' (MD-3268).
  local review_re='review|uat|done|released' qa_re='[^a-z]qa[^a-z]' kickoff_re='progress|develop'
  if [[ "$s" =~ $review_re ]] || [[ " $s " =~ $qa_re ]]; then echo review
  elif [[ "$s" =~ ready ]]; then echo ready
  elif [[ "$s" =~ $kickoff_re ]]; then echo kickoff
  else echo created
  fi
}

# Echo a stage's position (0 to 3), or nothing for an unknown stage.
rb_stage_index() {
  case "$1" in created) echo 0 ;; ready) echo 1 ;; kickoff) echo 2 ;; review) echo 3 ;; esac
}

# The header fields in order, each with the first stage that requires it.
rb_pilot_fields() {
  printf '%s\n' "Done|created" "Intent|created" "Type|created" "Deliverable type|created" \
    "Stakeholder|created" "Context|created" "Decision|created" "Engineer|ready" \
    "Acceptance criteria|ready" "Repo|kickoff" "Affected paths|kickoff"
}

# The section names, numbered 1 to 7.
rb_pilot_section_name() {
  case "$1" in
    1) echo "Problem" ;; 2) echo "Scope" ;; 3) echo "Pages & Roles" ;;
    4) echo "Pre-conditions & Test Data" ;; 5) echo "Acceptance Criteria" ;;
    6) echo "Design, Links & Decisions" ;; 7) echo "Change log" ;;
  esac
}

# The sections a type needs from ready on (pilot-template.md, "Sections by type").
rb_pilot_type_sections() {
  case "$1" in
    data)  echo "1 2 5" ;;
    spike) echo "1 2 6" ;;
    *)     echo "1 2 3 4 5 6" ;;
  esac
}

# A pilot value is real when the rubric says so and it isn't a [bracketed] stub or
# an Engineer that is still nobody ("not yet assigned"). Returns 0 real, 1 not.
rb_pilot_value_is_real() {
  rb_value_is_real "$1" || return 1
  local v="$1"
  case "$v" in
    *$'\n'*) v="$(printf '%s' "$v" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')" ;;
    *) v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}" ;;
  esac
  case "$v" in '['*']'|'?'|'??'|'????'|[Nn][Oo][Tt]' '[Yy][Ee][Tt]' '[Aa][Ss][Ss][Ii][Gg][Nn][Ee][Dd]|[Uu][Nn][Aa][Ss][Ss][Ii][Gg][Nn][Ee][Dd]) return 1 ;; esac
  return 0
}

# Echo the metadata header: the first fenced block's lines, or the whole text when
# there is no fence (a plain list of markers still grades).
rb_pilot_header() {
  if printf '%s\n' "$1" | grep -qE '^[[:space:]]*```'; then
    printf '%s\n' "$1" | awk '
      /^[[:space:]]*```/ { if (inside) exit; inside = 1; next }
      inside { print }'
  else
    printf '%s\n' "$1"
  fi
}

# Echo the text after the header's closing fence (all of it when there is no fence).
rb_pilot_body() {
  if printf '%s\n' "$1" | grep -qE '^[[:space:]]*```'; then
    printf '%s\n' "$1" | awk '
      done { print; next }
      /^[[:space:]]*```/ { fences++; if (fences == 2) done = 1; next }'
  else
    printf '%s\n' "$1"
  fi
}

# Echo the body of section <n> (the lines under `## <n>. …` up to the next numbered
# heading), trimmed of blank lines at either end.
rb_pilot_section() {
  rb_pilot_body "$1" | awk -v n="$2" '
    /^###?[[:space:]]*[0-9]\./ {
      h = $0; sub(/^#+[[:space:]]*/, "", h); num = substr(h, 1, 1)
      active = (num == n); next
    }
    active { print }' | sed -E '/./,$!d' | awk '{ lines[NR] = $0 } END {
      last = NR; while (last > 0 && lines[last] ~ /^[[:space:]]*$/) last--
      for (i = 1; i <= last; i++) print lines[i] }'
}

# Echo the numbers of the sections that have content, space-separated, in one pass.
rb_pilot_filled_sections() {
  rb_pilot_body "$1" | awk '
    /^###?[[:space:]]*[0-9]\./ { h = $0; sub(/^#+[[:space:]]*/, "", h); num = substr(h, 1, 1); next }
    num != "" && $0 !~ /^[[:space:]]*$/ { filled[num] = 1 }
    END { for (i = 1; i <= 7; i++) if (filled[i]) printf "%d ", i }'
}

# Echo the AC ids (AC1, AC2…) at the start of each line of stdin, upper-cased.
rb_pilot_ac_ids() {
  sed -nE 's/^[[:space:]]*(\*+[[:space:]]*)?([Aa][Cc][0-9]+)([^0-9A-Za-z_].*)?$/\2/p' | tr '[:lower:]' '[:upper:]'
}

# Echo the header's numbered AC ids, one per line.
rb_pilot_header_acs() {
  rb_acceptance_criteria_lines "$(rb_pilot_header "$1")" | rb_pilot_ac_ids
}

# Echo section 5's numbered AC ids, one per line.
rb_pilot_section_acs() {
  rb_pilot_section "$1" 5 | rb_pilot_ac_ids
}

# Echo `<decision><TAB><owner>` for each row of section 6's table whose status is Open.
rb_pilot_open_decisions() {
  rb_pilot_section "$1" 6 | awk -F'|' '
    /^[[:space:]]*\|/ && $0 !~ /^[[:space:]]*\|[[:space:]]*-/ {
      n = 0
      for (i = 2; i < NF; i++) { c = $i; gsub(/^[[:space:]]+|[[:space:]]+$/, "", c); cells[++n] = c }
      if (n >= 4 && tolower(cells[1]) != "date" && tolower(cells[4]) == "open")
        printf "%s\t%s\n", cells[2], cells[3]
    }'
}

# Is <text>'s Deliverable type research? Returns 0 yes, 1 no.
rb_pilot_is_research() {
  [ "$(rb_marker_value "$(rb_pilot_header "$1")" "Deliverable type" | tr '[:upper:]' '[:lower:]' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')" = research ]
}

# Echo what a pilot ticket lacks for <stage>, one per line, tagged:
#   spine:<Field>      Done, Deliverable type (none) or Context, Stakeholder (low)
#   section:<Field>    another field or section the stage requires (medium)
#   problem:<text>     a rule the ticket breaks (medium)
#   warning:<text>     advice that doesn't change the verdict
# Args: <text> <stage> [<prefix_ok>]. A valid summary PREFIX stands in for a
# missing Repo, as in the marker rubric.
rb_pilot_missing() {
  local text="$1" stage="${2:-created}" prefix_ok="${3:-0}"
  local header type at entry field from value n need has_acs acs h s
  header="$(rb_pilot_header "$text")"
  type="$(rb_type "$text")"
  at="$(rb_stage_index "$stage")"; [ -n "$at" ] || at=0
  has_acs=0; case " $(rb_pilot_type_sections "$type") " in *" 5 "*) has_acs=1 ;; esac
  acs="$(rb_pilot_header_acs "$text")"
  while IFS= read -r entry; do
    field="${entry%%|*}"; from="${entry#*|}"
    value="$(rb_marker_value "$header" "$field")"
    case "$field" in
      Done)
        # A Done that asks is no Done, at every stage (SR-6176).
        if ! rb_pilot_value_is_real "$value" || rb_ends_question "$value"; then printf 'spine:Done\n'; fi
        continue ;;
      "Deliverable type"|Context|Stakeholder)
        rb_pilot_value_is_real "$value" || printf 'spine:%s\n' "$field"
        continue ;;
      Type) continue ;;   # a pilot type is already known
      "Acceptance criteria")
        # Questions, uncheckable criteria and command gates hold any stage below high (#130).
        if [ -n "$(rb_acceptance_criteria_lines "$header")" ] \
          && { [ -n "$(rb_command_gate_criteria "$header")" ] || [ -n "$(rb_uncheckable_criteria "$header")" ]; }; then
          printf 'section:Acceptance criteria\n'
        elif [ "$at" -ge "$(rb_stage_index "$from")" ] && [ "$has_acs" = 1 ] \
          && [ "$(printf '%s\n' "$acs" | sed '/^$/d' | wc -l | tr -d ' ')" -lt 2 ]; then
          printf 'section:Acceptance criteria\n'
        fi
        continue ;;
    esac
    [ "$at" -ge "$(rb_stage_index "$from")" ] || continue
    case "$field" in
      Intent)
        if ! rb_pilot_value_is_real "$value" || rb_ends_question "$value"; then printf 'section:Intent\n'; fi ;;
      Repo)
        if ! rb_pilot_value_is_real "$value"; then
          [ "$prefix_ok" = 1 ] || printf 'section:Repo\n'
        else
          rb_repo_valid "$header" || printf 'section:Repo\n'
        fi ;;
      "Affected paths")
        # Research produces no change to the code, so there are no paths to name.
        rb_pilot_is_research "$text" && continue
        rb_pilot_value_is_real "$value" || printf 'section:Affected paths\n' ;;
      *)
        rb_pilot_value_is_real "$value" || printf 'section:%s\n' "$field" ;;
    esac
  done < <(rb_pilot_fields)

  # Sections: section 1 from creation, the type's sections from ready on, and the
  # change log (section 7) once development starts, except for a spike
  # (pilot-template.md, "Sections by type").
  need=1; [ "$at" -ge 1 ] && need="$(rb_pilot_type_sections "$type")"
  [ "$at" -ge 2 ] && [ "$type" != spike ] && need="$need 7"
  local filled; filled=" $(rb_pilot_filled_sections "$text")"
  for n in $need; do
    case "$filled" in *" $n "*) ;; *) printf 'section:section %s. %s\n' "$n" "$(rb_pilot_section_name "$n")" ;; esac
  done

  if [ "$at" -ge 1 ]; then
    while IFS="$(printf '\t')" read -r h s; do
      [ -n "$h" ] || continue
      printf 'problem:Open decision at %s: "%s" (owner: %s). From ready on, an unknown is a decision with an owner, never Open.\n' \
        "$stage" "$h" "${s:-none}"
    done < <(rb_pilot_open_decisions "$text")
    if [ "$has_acs" = 1 ] && [ -n "$acs" ]; then
      h="$(printf '%s\n' "$acs" | sed '/^$/d' | paste -sd, -)"
      s="$(rb_pilot_section_acs "$text" | sed '/^$/d' | paste -sd, -)"
      [ "$h" = "$s" ] || printf "problem:Header ACs (%s) don't match section 5 (%s). Give both the same numbers.\n" "${h:-none}" "${s:-none}"
    fi
  fi

  # A product ticket says what and why, never how, until an engineer takes it.
  if [ "$type" = product ] && [ "$at" -lt 2 ]; then
    for field in Repo "Affected paths"; do
      rb_value_is_real "$(rb_marker_value "$header" "$field")" \
        && printf "problem:%s is the engineer's to fill at kickoff, not in a product ticket.\n" "$field"
    done
    local code_re='[A-Za-z0-9_./-]+\.(ts|tsx|js|jsx|mjs|cjs|vue|py|sql|php|rb|go|java|kt|swift|cs|scss|css|sh|ya?ml|graphql)([^A-Za-z0-9_]|$)|[A-Za-z0-9_]+\(\)'
    for n in 1 2 3 4 5 6 7; do
      value="$(rb_pilot_section "$text" "$n" | grep -oE "$code_re" | head -1 | sed -E 's/[^A-Za-z0-9_)]$//')"
      [ -n "$value" ] && printf 'warning:section %s names code ("%s"): leave how to build it to the engineer.\n' "$n" "$value"
    done
  fi
  return 0
}

# Echo the verdict for a pilot ticket at <stage>, on the same four-step ladder.
rb_pilot_verdict() {
  local miss; miss="$(rb_pilot_missing "$1" "${2:-created}" "${3:-0}")"
  if grep -qxE 'spine:(Done|Deliverable type)' <<< "$miss"; then echo "none: needs human direction"; return; fi
  grep -q '^spine:' <<< "$miss" && { echo "low: needs enrichment"; return; }
  grep -qE '^(section|problem):' <<< "$miss" && { echo "medium: routable but thin"; return; }
  echo "high: actionable"
}

# --- bug template (rubric-version 6, MD-3431) ---------------------------------
# A bug follows QA's bug template (pilot-template.md, "Bug tickets"): no metadata
# header, a title in the form "[FE|BE] Area > Page: symptom", one field per line,
# then the fields of one variant: a Bug (found on PROD) or a Dev Bug (found on a PR,
# dev or stage). Baton (SR-6358) and Scout (MD-3432) mirror these rules; keep them
# in lockstep.

# Echo <field><TAB><value> for each bug template field in <text> (the first of each
# name wins), and SEP<TAB>bug or SEP<TAB>dev-bug for each variant divider
# ("--- Bug (found on PROD) ---"). A value is the rest of the field's line plus the
# lines under it up to the next field, joined by " ; ", with list markers, bare
# "Label:" stubs and unanswered "Y / N / Not checked" left out. An empty value means
# the line is there but not filled in. Labels may be bold (**Actual:**).
rb_bug_fields() {
  printf '%s\n' "$1" | perl -CSD -e '
    my $p = qr/(?:\s*\([^)]*\))?/;   # an optional "(...)" note after a label
    my @F = (
      ["Title",                      qr/title\s*:/i],
      ["Environment",                qr/environment$p\s*:/i],
      ["URL",                        qr/(?:page\s+)?url\s*:/i],
      ["Role & account",             qr/role\s*(?:&|and)\s*account\s*:/i],
      ["Browser / device",           qr/browser\s*\/\s*device$p\s*:/i],
      ["Pre-conditions & test data", qr/pre-?\s*conditions\s*(?:&|and)\s*test\s+data\s*:/i],
      ["Steps to reproduce",         qr/steps\s+to\s+reproduce\s*:/i],
      ["Actual",                     qr/actual(?:\s+result)?\s*:/i],
      # "Expected TBD — @PM", as the template writes it, has no colon.
      ["Expected",                   qr/expected(?:\s+result)?(?:(?:\s*\+\s*source)?\s*:|\s+(?=tbd\b))/i],
      ["Source",                     qr/source\s*:/i],
      ["Evidence",                   qr/evidence\s*:/i],
      ["Frequency",                  qr/frequency$p\s*:/i],
      ["Technical notes",            qr/technical\s+notes$p\s*:/i],
      ["Reported by",                qr/reported\s+by(?:\s*\/\s*customer)?(?:\s*\/\s*(?:support\s+)?ticket)?\s*:/i],
      ["Impact",                     qr/impact$p\s*:/i],
      ["Workaround",                 qr/workaround$p\s*:/i],
      ["Since when",                 qr/since\s+when(?:\s*\/\s*suspected\s+release)?$p\s*:/i],
      ["Data fix needed",            qr/data\s+fix\s+needed$p\s*:/i],
      ["Found in",                   qr/found\s+in$p(?:\s*\+\s*ac\s+violated)?\s*:/i],
      ["Also on staging",            qr/also\s+on\s+staging\s*\?\s*:?/i],
      ["Also on master / prod",      qr/also\s+on\s+master\s*\/\s*prod(?:uction)?\s*\?\s*:?/i],
      ["Release blocker",            qr/release\s+blocker\s*\?$p\s*:?/i],
    );
    my (%val, @order, @seps, $cur);
    while (my $l = <STDIN>) {
      chomp $l;
      $l =~ s/\*\*|__//g;
      $l =~ s/^\s+|\s+$//g;
      if ($l =~ /^-{2,}\s*(dev\s+bug|bug)\b/i) { push @seps, (lc($1) =~ /dev/ ? "dev-bug" : "bug"); undef $cur; next; }
      # A rule, a heading or the PR line ends the field above it.
      if ($l =~ /^(?:-{3,}|#|PRs*:)/i) { undef $cur; next; }
      my $hit;
      for my $f (@F) { if ($l =~ /^$f->[1]\s*(.*)$/) { $hit = [$f->[0], $1]; last; } }
      if ($hit) {
        if (exists $val{$hit->[0]}) { undef $cur; next; }
        $cur = $hit->[0]; push @order, $cur; $val{$cur} = [$hit->[1]];
        undef $cur if $hit->[0] eq "Title";   # a title is one line
        next;
      }
      push @{$val{$cur}}, $l if defined $cur;
    }
    # "Expected: ...   Source: ..." on one line, as in the template.
    if (exists $val{"Expected"} && $val{"Expected"}[0] =~ /^(.*?)\s*\bsource\s*:\s*(.*)$/i) {
      $val{"Expected"}[0] = $1;
      if (!exists $val{"Source"}) { push @order, "Source"; $val{"Source"} = [$2]; }
    }
    for my $n (@order) {
      my @kept;
      for my $v (@{$val{$n}}) {
        $v =~ s/^(?:[-*\x{2022}]|\d+[.)])\s*//;
        $v =~ s/^\s+|\s+$//g;
        next if $v eq "" || $v =~ /^[^:]{1,60}:$/ || $v =~ /^y\s*\/\s*n\s*\/\s*not\s+checked$/i;
        push @kept, $v;
      }
      print "$n\t", join(" ; ", @kept), "\n";
    }
    print "SEP\t$_\n" for @seps;
  '
}

# Echo field <name>'s value from rb_bug_fields output <fields>. Returns 1 when the
# field is not there at all (an empty value returns 0).
rb_bug_value() {
  local line name
  while IFS= read -r line; do
    name="${line%%	*}"
    if [ -n "$line" ] && [ "$name" = "$2" ]; then
      printf '%s\n' "${line#*	}"
      return 0
    fi
  done <<< "$1"
  return 1
}

# Does <text> have the bug template's shape: two or more of its core fields, or a
# variant divider? Returns 0 yes, 1 no.
rb_bug_shape() {
  local n
  n="$(rb_bug_fields "$1" | awk -F'\t' '
    $1 == "SEP" { n += 2 }
    $1 ~ /^(Steps to reproduce|Actual|Expected|Role & account|Pre-conditions & test data|Evidence|Reported by|Found in)$/ { n++ }
    END { print n + 0 }')"
  [ "$n" -ge 2 ]
}

# Is <title> in the form "[FE|BE] Area > Page: symptom"? [FE/BE] is both.
rb_bug_title_valid() {
  local re='^\[(FE|BE|FE/BE)\][[:space:]]+[^>:]*[^>:[:space:]][^>:]*>[^:]*[^:[:space:]][^:]*:[[:space:]]*[^[:space:]]'
  [[ "$1" =~ $re ]]
}

# Echo the variant a bug's Environment gives (bug for Prod, dev-bug for Staging, Dev
# or PR), or nothing when it names none of them.
rb_bug_env_variant() {
  local low; low="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  local prod_re='(^|[^a-z])prod(uction)?([^a-z]|$)' dev_re='(^|[^a-z])(stag(e|ing)|dev|pr)([^a-z]|$)'
  if [[ "$low" =~ $prod_re ]]; then echo bug
  elif [[ "$low" =~ $dev_re ]]; then echo dev-bug
  fi
}

# Echo the variant the fields themselves show (the divider, else the variant's own
# fields), or nothing. Takes rb_bug_fields output.
rb_bug_field_variant() {
  local seps; seps="$(printf '%s\n' "$1" | awk -F'\t' '$1 == "SEP" { print $2 }' | sort -u)"
  if [ -n "$seps" ]; then printf '%s\n' "$seps" | head -1; return; fi
  if rb_bug_value "$1" "Reported by" >/dev/null || rb_bug_value "$1" "Also on staging" >/dev/null; then echo bug
  elif rb_bug_value "$1" "Found in" >/dev/null || rb_bug_value "$1" "Also on master / prod" >/dev/null; then echo dev-bug
  fi
}

# Echo the bug's variant, bug or dev-bug: from its Environment, else its fields, else
# <hint> (the Jira issue type: Issue in BUGS is a Bug, Dev Bug in SR a Dev Bug).
rb_bug_variant() {   # $1 = text, $2 = hint
  local f v; f="$(rb_bug_fields "$1")"
  v="$(rb_bug_env_variant "$(rb_bug_value "$f" Environment || true)")"
  [ -n "$v" ] || v="$(rb_bug_field_variant "$f")"
  [ -n "$v" ] || v="${2:-}"
  printf '%s\n' "$v"
}

# Echo where a variant is filed: a Bug in BUGS as an Issue, a Dev Bug in SR as a Dev Bug.
rb_bug_board() {
  case "$1" in bug) echo "BUGS as an Issue" ;; dev-bug) echo "SR as a Dev Bug" ;; esac
}

# Echo "Bug" or "Dev Bug" for a variant.
rb_bug_variant_name() {
  case "$1" in bug) echo Bug ;; dev-bug) echo "Dev Bug" ;; *) echo "$1" ;; esac
}

# Echo a bug's stage for a Jira status. A bug is resolved once it is Fixed, Resolved
# or released, so those statuses are review as well.
rb_bug_stage_for_status() {
  local s; s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  local resolved_re='fixed|resolved|release'
  if [[ "$s" =~ $resolved_re ]]; then echo review; else rb_stage_for_status "$1"; fi
}

# Echo what a bug lacks, one per line, tagged as rb_pilot_missing does:
#   spine:<Field>     Steps to reproduce, Actual, Expected
#   section:<Field>   another required field: Title, Environment, URL, Role & account,
#                     Pre-conditions & test data, Expected source, Evidence, and the
#                     variant's own (Reported by and Also on staging for a Bug, and
#                     Impact from review on; Found in and Also on master / prod for a
#                     Dev Bug)
#   problem:<text>    a rule the bug breaks
#   warning:<text>    advice that doesn't change the verdict
# Args: <text> [<stage>] [<summary>] [<variant hint>]. The title is <summary> when
# given, else the text's Title: line.
rb_bug_missing() {
  local text="$1" stage="${2:-created}" summary="${3:-}" hint="${4:-}"
  local f title env env_v field_v variant at name value expected checked
  f="$(rb_bug_fields "$text")"
  at="$(rb_stage_index "$stage")"; [ -n "$at" ] || at=0

  title="$summary"; [ -n "$title" ] || title="$(rb_bug_value "$f" Title || true)"
  if ! rb_pilot_value_is_real "$title"; then printf 'section:Title\n'
  elif ! rb_bug_title_valid "$title"; then
    printf 'problem:Title "%s" is not in the form "[FE|BE] Area > Page: symptom". Name the symptom, not the cause.\n' "$title"
  fi

  for name in "Steps to reproduce" Actual; do
    rb_pilot_value_is_real "$(rb_bug_value "$f" "$name" || true)" || printf 'spine:%s\n' "$name"
  done
  expected="$(rb_bug_value "$f" Expected || true)"
  if printf '%s' "$expected" | grep -iqE '^tbd([^a-z]|$)'; then
    # "Expected TBD — @PM": unknown, and the PM who decides is named (QA's rule). The
    # mention stands alone (an email address is not one); the template's own "@PM", in
    # any case, or an "@<PM>" stub names nobody.
    if printf '%s' "$expected" | grep -qE '(^|[[:space:](])@[[:alnum:]]' \
      && ! printf '%s' "$expected" | grep -qiE '(^|[[:space:](])@pm([^[:alnum:]]|$)'; then
      printf 'warning:Expected is TBD. Move the ticket to Clarification and tag the PM, rather than guess.\n'
    else
      printf 'spine:Expected\n'
      printf 'problem:Expected is TBD with no PM named. Write "Expected TBD — @PM" and tag the PM who decides.\n'
    fi
  elif ! rb_pilot_value_is_real "$expected"; then printf 'spine:Expected\n'
  elif ! rb_pilot_value_is_real "$(rb_bug_value "$f" Source || true)"; then
    printf 'section:Expected source\n'
  fi

  env="$(rb_bug_value "$f" Environment || true)"
  env_v="$(rb_bug_env_variant "$env")"
  field_v="$(rb_bug_field_variant "$f")"
  if ! rb_pilot_value_is_real "$env"; then printf 'section:Environment\n'
  elif [ -z "$env_v" ]; then
    printf 'problem:Environment "%s" names none of Prod, Staging, Dev, PR.\n' "$env"
  fi
  for name in URL "Role & account" "Pre-conditions & test data" Evidence; do
    rb_pilot_value_is_real "$(rb_bug_value "$f" "$name" || true)" || printf 'section:%s\n' "$name"
  done

  if [ "$(printf '%s\n' "$f" | awk -F'\t' '$1 == "SEP" { print $2 }' | sort -u | wc -l | tr -d ' ')" -gt 1 ]; then
    printf 'problem:The ticket has the fields of both a Bug and a Dev Bug. Keep only the variant its environment gives.\n'
  elif [ -n "$env_v" ] && [ -n "$field_v" ] && [ "$env_v" != "$field_v" ]; then
    printf 'problem:Environment "%s" makes this a %s, but it has the fields of a %s. Found on PROD is a Bug; found on a PR, dev or stage is a Dev Bug.\n' \
      "$env" "$(rb_bug_variant_name "$env_v")" "$(rb_bug_variant_name "$field_v")"
  fi
  variant="$env_v"; [ -n "$variant" ] || variant="$field_v"
  # The Jira issue type (the hint) is the board the bug is on. A description that names
  # the other variant is on the wrong board, however complete it is.
  if [ -n "$hint" ] && [ -n "$variant" ] && [ "$hint" != "$variant" ]; then
    printf 'problem:The ticket is filed as a %s, but its description makes it a %s, which belongs in %s. Refile it there and link this ticket.\n' \
      "$(rb_bug_variant_name "$hint")" "$(rb_bug_variant_name "$variant")" "$(rb_bug_board "$variant")"
  fi
  # With --key the Jira project is part of the board too: a Bug lives in BUGS, a Dev Bug in SR.
  if [ -n "$hint" ] && [ -n "${RB_BUG_PROJECT:-}" ] && { [ -z "$variant" ] || [ "$hint" = "$variant" ]; }; then
    local want=SR; [ "$hint" = bug ] && want=BUGS
    [ "$RB_BUG_PROJECT" = "$want" ] \
      || printf 'problem:The ticket is in %s, but a %s belongs in %s. Refile it there and link this ticket.\n' \
        "$RB_BUG_PROJECT" "$(rb_bug_variant_name "$hint")" "$(rb_bug_board "$hint")"
  fi
  [ -n "$variant" ] || variant="$hint"
  checked="|Title|Steps to reproduce|Actual|Expected|Source|Environment|URL|Role & account|Pre-conditions & test data|Evidence|"
  case "$variant" in
    bug)
      for name in "Reported by" "Also on staging"; do
        rb_pilot_value_is_real "$(rb_bug_value "$f" "$name" || true)" || printf 'section:%s\n' "$name"
      done
      checked="${checked}Reported by|Also on staging|"
      # Impact is optional at creation and required before the bug is resolved.
      if [ "$at" -ge 3 ]; then
        rb_pilot_value_is_real "$(rb_bug_value "$f" Impact || true)" || printf 'section:Impact\n'
        checked="${checked}Impact|"
      fi ;;
    dev-bug)
      for name in "Found in" "Also on master / prod"; do
        rb_pilot_value_is_real "$(rb_bug_value "$f" "$name" || true)" || printf 'section:%s\n' "$name"
      done
      checked="${checked}Found in|Also on master / prod|" ;;
  esac

  # No empty template fields: an optional line is filled in with N/A or deleted.
  while IFS="$(printf '\t')" read -r name value; do
    [ -n "$name" ] && [ "$name" != SEP ] || continue
    case "$checked" in *"|$name|"*) continue ;; esac
    [ -n "$value" ] || printf 'problem:%s is empty. Fill it in with N/A or delete the line.\n' "$name"
  done <<< "$f"
  return 0
}

# Echo the verdict for a bug on the same four-step ladder: none when it has none of
# steps, actual and expected; low when it lacks one; medium for another gap or a
# broken rule. Same args as rb_bug_missing.
rb_bug_verdict() {
  local miss; miss="$(rb_bug_missing "$@")"
  if [ "$(grep -c '^spine:' <<< "$miss")" -ge 3 ]; then echo "none: needs human direction"; return; fi
  grep -q '^spine:' <<< "$miss" && { echo "low: needs enrichment"; return; }
  grep -qE '^(section|problem):' <<< "$miss" && { echo "medium: routable but thin"; return; }
  echo "high: actionable"
}

# --- assessment --------------------------------------------------------------

# Echo the missing markers, one per line, tagged by class:
#   spine:<Key>     a required spine marker is absent
#   section:<Key>   a required work-type section marker is absent
#   rec:<Key>       a recommended marker (Decision or Intent) is absent
# Args: <text> [<prefix_ok>]  — prefix_ok=1 means the summary carries a valid
# PREFIX:, which satisfies engineering's Repo requirement on its own.
# Args: <text> [<prefix_ok>] [<stage>] [<summary>] [<variant hint>] — a pilot type
# (product, engineering, data, spike) is graded by rb_pilot_missing for <stage>
# (default created) instead, and a bug by rb_bug_missing, which add problem: and
# warning: lines.
rb_missing() {
  local text="$1" prefix_ok="${2:-0}" type
  type="$(rb_type "$text")"
  if [ "$type" = bug ]; then rb_bug_missing "$text" "${3:-created}" "${4:-}" "${5:-}"; return; fi
  if rb_is_pilot_type "$type"; then rb_pilot_missing "$text" "${3:-created}" "$prefix_ok"; return; fi
  rb_present "$text" Done || printf 'spine:Done\n'
  rb_present "$text" Context || printf 'spine:Context\n'
  type="$(rb_type "$text")"
  if rb_present "$text" Type && [ -n "$type" ]; then
    rb_deliverable_type_valid "$text" "$type" || printf 'spine:Deliverable type\n'
  else
    printf 'spine:Type\n'
    rb_present "$text" "Deliverable type" || printf 'spine:Deliverable type\n'
  fi
  rb_present "$text" Decision || printf 'rec:%s\n' Decision
  rb_present "$text" Intent || printf 'rec:%s\n' Intent
  if [ -n "$type" ]; then
    local IFS='|' ms m
    read -ra ms <<< "$(rb_section_markers "$type")"
    for m in "${ms[@]}"; do
      # A PREFIX stands in for a missing Repo, but an explicit Repo is still validated.
      [ "$m" = Repo ] && [ "$prefix_ok" = 1 ] && ! rb_marker_present "$text" Repo && continue
      # Research produces no change to the code, so there are no paths to name.
      [ "$m" = "Affected paths" ] && rb_is_research "$text" && continue
      rb_present "$text" "$m" || printf 'section:%s\n' "$m"
    done
  fi
}

# Echo the canonical verdict string for <text> [<prefix_ok>] [<stage>]. This ladder
# mirrors Scout triage exactly (ticket-rubric.md → "The verdict mapping"); a pilot
# type is graded for <stage> (default created) by rb_pilot_verdict, and a bug by
# rb_bug_verdict, which also takes [<summary>] [<variant hint>].
rb_verdict() {
  if [ "$(rb_type "$1")" = bug ]; then
    rb_bug_verdict "$1" "${3:-created}" "${4:-}" "${5:-}"; return
  fi
  if rb_is_pilot_type "$(rb_type "$1")"; then
    rb_pilot_verdict "$1" "${3:-created}" "${2:-0}"; return
  fi
  local miss; miss="$(rb_missing "$1" "${2:-0}")"
  if grep -qxE 'spine:(Done|Deliverable type)' <<< "$miss"; then
    echo "none: needs human direction"; return
  fi
  grep -q '^spine:'   <<< "$miss" && { echo "low: needs enrichment"; return; }
  grep -q '^section:' <<< "$miss" && { echo "medium: routable but thin"; return; }
  # SR-6176: an Intent that asks is reported as recommended-missing, and still keeps
  # an otherwise complete ticket below high.
  local intent; intent="$(rb_marker_value "$1" Intent || true)"
  if rb_value_is_real "$intent" && rb_ends_question "$intent"; then
    echo "medium: routable but thin"; return
  fi
  echo "high: actionable"
}
