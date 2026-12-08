---
name: jira-ticket-enricher
model: sonnet
effort: medium
fallback:
  cost: low
  skip_when: "Use tron:jira-ticket-enricher only when source material has been gathered. Run tron:jira-source-discovery first if the ticket has no known context."
  stage_skips:
    - stage: "Self-check against rubric"
      skip_when: "User confirms the draft is complete and accurate"
description: "Take a Jira ticket with its discovered sources and write an enriched, implementation-ready description, using the shared ticket rubric to produce machine-readable markers; product, engineering, data and spike tickets are written in the Ticketing pilot template (an engineering ticket's brief as its <KEY>-engineering.md attachment), bug tickets in QA's bug template (Bug or Dev Bug, with Priority and Environment), and the self-check names each missing pilot or bug field for the ticket's stage. Use after tron:jira-source-discovery has gathered the context: 'write the enriched description for MD-1234', 'draft the ticket from these sources'. Jira-write skill — it edits ticket descriptions only after the user confirms."
allowed-tools:
  - Bash
  - Read
  - Write
  - AskUserQuestion
scout:
  surface: developer
  effects: [jira]
  inputs:
    - key: ticket
      label: "Ticket key"
      type: text
      required: true
      placeholder: "MD-1234"
    - key: sources
      label: "Source metadata"
      type: textarea
      required: false
      help: "Source metadata from jira-source-discovery, or paste links directly"
---

# /jira-ticket-enricher — Jira ticket enricher

Take a Jira ticket and its discovered sources, then draft and write an enriched, implementation-ready description. This is a Jira-write skill — it edits ticket descriptions only after the user confirms.

## When to use

- After `tron:jira-source-discovery` has gathered context
- You have source links and want them turned into a rubric-compliant description
- You need to write enriched descriptions for one ticket or a batch

## Authorization rule

- If the user explicitly asks to enrich tickets, you may write the descriptions after drafting them.
- If the user only asks you to look, triage, or inspect, show a preview and ask before editing.
- If source links or destination assumptions are ambiguous, ask before writing.

## Fast path

```bash
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tron-enrich-jira-ticket.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
MD="$WORK/<KEY>.md"
ADF_FILE="$WORK/<KEY>.adf.json"
```

### 1. Draft the enriched description

Use the base shape in [`reference/description-template.md`](reference/description-template.md) — it has a full worked example. For a pilot type (below) its "Pilot types" section replaces the base shape. The base shape is the rubric's fenced machine header (spine + the section markers for the ticket's `Type`) followed by human prose. Add only the prose sections a ticket needs, and never include empty sections. For a `marketing-pages` `/resources/toolkit` item sourced from a Google Doc, layer `reference/toolkit-playbook.md` on top of that base shape.

Fill the machine header from the sources you gathered or were given: `Done`, `Type`, `Deliverable type`, `Context`, `Decision`, and the `Type`'s section markers. Add optional `Intent` only when a source establishes the one-sentence desired user or system outcome, rather than merely naming an implementation. Do not invent a value for any marker you cannot ground in a real source.

When the destination repo is known, also emit the `Destination repo:` line under `## Sources` verbatim — the literal label text and backtick-wrapped value. Do not paraphrase it. tron-os's dispatch router greps this marker to route work.

The rubric itself is the shared [`tools/ticket/ticket-rubric.md`](../../tools/ticket/ticket-rubric.md) — the single source of truth for the spine, the per-type section markers, and the verdict ladder.

#### Pilot types: product, engineering, data, spike

These are written in the pilot template, [`tools/ticket/pilot-template.md`](../../tools/ticket/pilot-template.md) (rubric-version 6), not the marker shape: the fenced metadata header (with `Stakeholder`, `Engineer` and criteria numbered `AC1`, `AC2`…), then sections `## 1. Problem` to `## 7. Change log`, with the sections the type needs. The "Pilot types" section of `reference/description-template.md` says what goes where.

- **Stakeholder is never inferred.** Keep the ticket's existing `Stakeholder:` as written. If it has none, ask the user who decides and signs off, even when a source names someone; never take it from the reporter, the assignee or the parent. A ticket without one stays `low: needs enrichment`, and you say so.
- **Engineering keeps two parts.** Write the whole template as `<KEY>-engineering.md` and attach it (step 3); the description stays the people summary. Leave a description product wrote as it is (pilot rule 5: kickoff fills in the brief, on the same ticket).
- **Product, data and spike** keep the whole template in the description. A product ticket names no `Repo`, `Affected paths` or code before kickoff.

#### Bug tickets

A bug (a BUGS Issue, an SR Dev Bug, or a ticket that reports one) is written in QA's bug template, the "Bug tickets" section of [`tools/ticket/pilot-template.md`](../../tools/ticket/pilot-template.md), as "How the plugin files a bug" there says: no metadata header and no Stakeholder; the PR line, then `Environment: …`, the core fields, and one variant's divider and fields, with a blank line between fields.

- **The variant follows where it was found.** On PROD it is a Bug, which belongs in BUGS; on a PR, dev or stage a Dev Bug, which belongs in SR.
- **Rewrite a bug in place only where it belongs**: a bug found on PROD that is a BUGS Issue, or a bug found on a PR, dev or stage that is an SR Dev Bug (or Bug). Anything else is one routing case: a bug filed as another issue type (an MD Task, a Story), which the live lint would not grade as a bug, or a bug on the other variant's board (a production bug filed as an SR Dev Bug, a staging bug filed as a BUGS Issue). Say so, and offer `tron:create-ticket` to file it as the right Bug or Dev Bug, linked to the old ticket. Never move or retype it yourself.
- **The title is the summary**, in the form `[FE|BE] Area > Page: symptom`. When the summary isn't, propose one and change it (`acli jira workitem edit --key <KEY> --summary "…" --yes`) only after the user confirms.
- **Priority:** keep the ticket's own. When a source gives a different one, set it after the user confirms: `bash "$TICKET_DIR/file-bug.sh" priority <KEY> <Priority>`. A ticket with none gets Medium.
- **Expected** is never guessed: `Expected TBD — @<PM>` when nobody knows. **Release blocker** is never set or answered: a person decides. Leave the status as it is.

### 2. Self-check against the rubric before writing

```bash
TICKET_DIR="${CLAUDE_PLUGIN_ROOT:-$CLAUDE_SKILL_DIR/../..}/tools/ticket"
# A pilot ticket is graded for its stage: pass its current Jira status.
bash "$TICKET_DIR/rubric-lint.sh" --file "$MD" --status "<the ticket's Jira status>" \
  --summary "<the ticket's current summary>" | jq '{verdict, stage, missing, issues}'
```

A `medium: routable but thin` verdict is acceptable when a genuine detail is still unknown. Name every gap to the user by the name the lint gives (`Stakeholder`, `Engineer`, `section 4. Pre-conditions & Test Data`, an Open decision at ready). After writing to Jira, verify the live ticket (for an engineering ticket, this reads the brief attachment):

```bash
bash "$TICKET_DIR/rubric-lint.sh" --key <KEY> | jq '{verdict, stage, source, missing, issues}'
```

### 3. Convert to ADF and update Jira

The description of every type starts with the PR line (`PR: …   Test Branch: …   Branch: …`), which md-to-adf turns into the three colored panels. Carry over the ticket's existing PR, Test Branch and Branch values exactly; never drop or blank them, since engineering fills them in.

```bash
ADF="${CLAUDE_PLUGIN_ROOT:-$CLAUDE_SKILL_DIR/../..}/tools/md-to-adf/md-to-adf.mjs"
node "$ADF" < "$MD" > "$ADF_FILE"
acli jira workitem edit --key <KEY> --description-file "$ADF_FILE" --yes
```

For an engineering pilot ticket, attach the brief instead of (or as well as, when the description is still thin) editing the description. The newest `<KEY>-engineering.md` is the brief, so a new upload replaces the old one for every reader:

```bash
bash "$TICKET_DIR/brief-attachment.sh" upload <KEY> "$WORK/<KEY>-engineering.md"
```

### 4. Verify

```bash
acli jira workitem view <KEY> --fields summary,description --json \
  | jq -r '.fields.summary, (.fields.description.content[0].content[0].text // "description present")'
```

## Quality rules

- Use direct, concrete instructions. The ticket should be enough for a developer to start without hunting through comments, the parent, or a linked ticket.
- Preserve the source link in the enriched description even if it already exists in a comment or on a linked ticket.
- Keep descriptions scannable with headings and bullets.
- Do not paste the full source document into Jira unless the user asks. Link to the source and summarize.
- Do not invent fields that are not supported by the destination schema.
- Facilitron voice in the prose you draft: see [tools/voice/facilitron-voice.md](../../tools/voice/facilitron-voice.md).
- Always use `tools/md-to-adf` with `--description-file` — never pass raw markdown to `acli --description`.
