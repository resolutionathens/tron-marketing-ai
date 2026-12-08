# Pilot ticket template (rubric-version: 6)

From the [Ticketing pilot](https://facilitron.atlassian.net/wiki/spaces/MD/pages/4427612174/Ticketing+pilot) page, which
combines Olga Bronin's [template review](https://facilitron.atlassian.net/wiki/x/AQBaBgE) with the MD metadata header.

**This file is the canonical copy** of the pilot template (MD-3405, Ian, Nov 16 2026). It was copied from Baton's
tron-coordinator-do `skills/write-ticket/reference/template.md` at `e6c74b8`; from now on Baton mirrors this file
(SR-6185), not the other way round. The executable form is the pilot section of
[`rubric-lib.sh`](rubric-lib.sh) (`rb_pilot_*`), which `rubric-lint.sh` runs for the pilot types `product`,
`engineering`, `data` and `spike`. Change the two together, and bump `rubric-version` here and in
[`ticket-rubric.md`](ticket-rubric.md). A bug follows QA's bug template instead ([Bug tickets](#bug-tickets)),
graded by `rb_bug_*`. Design, content, campaign-asset and cms tickets keep the marker rubric in
`ticket-rubric.md`.

## Contents

- [Where it lives](#where-it-lives)
- [Stages](#stages)
- [Metadata header](#metadata-header)
- [Sections](#sections)
- [Rules](#rules)
- [Sections by type](#sections-by-type)
- [Bug tickets](#bug-tickets)

## Where it lives

An engineering ticket has two parts (SR-5935):

- **The description** is for people: Done, Intent, Stakeholder, Problem, Scope and the ACs in plain language, in the
  shape below. It keeps the `Stakeholder:` line because Baton reads it there to find who decides. Nothing about how.
- **The attachment `<KEY>-engineering.md`** is the brief: this whole template, header and all seven sections. The
  template check, Baton's inspection and Builder read it. With several attachments of that name, the newest is the brief.

```markdown
PR: [add PR]   Test Branch: [add link]   Branch: [add name]

**Done:** <the observable end state>

**Intent:** <why it matters>

**Stakeholder:** <who decides, comma-separated>

### Problem
As a <role>, I need <capability> so that <outcome>.
Today: <what happens now>.

### Scope
In scope: <…>
Out of scope: <…>
At risk: <…>

### Acceptance criteria
- AC1 <plain language>
- AC2 <…>

The engineering brief (affected paths, decisions, test data, change log) is the attached engineering file.
```

**The PR line leads every ticket.** In a Jira description of any type, `PR: …   Test Branch: …   Branch: …` comes
first, above everything else. md-to-adf turns it into three panels, the way QA formats them by hand (SR-4339): PR in
a note panel (purple), Test Branch in an info panel (blue), Branch in a success panel (green), each label in bold. The
check reads the fields from the panels as before.

A product ticket has no attachment until kickoff: the whole template is its description. So do tickets written before
SR-5935, which still check against their description. Builder only builds from an attachment, so one of those needs its
brief attached first.

## Stages

| Stage | Jira status | What it means |
|---|---|---|
| created | Backlog, To Do | Filed; the problem and who decides are known |
| ready | Ready to Develop | Product is done: ACs agreed, no Open decisions |
| kickoff | In Progress, In Development | The engineer has filled in the engineering detail |
| review | Dev Review, In Review, QA, Done | Code exists |

## Metadata header

A fenced code block, first in the brief (the attachment, or the description if there is none, where only the PR line comes before it). Agents read this; one `Key: value` per line.

| Field | What it holds | Who supplies it | Required from |
|---|---|---|---|
| Done | The observable end state | Drafted from the source, stakeholder confirms | created |
| Intent | The reason: the problem or why it matters. Not the same as Done | Drafted from the source, stakeholder confirms | created |
| Type | `product` (written by product) or `engineering`, `data`, `spike`. A bug has no header ([Bug tickets](#bug-tickets)) | Derived, confirmed | created |
| Deliverable type | `pr`, `research`, `report`… | Derived, confirmed | created |
| Stakeholder | One or more people who decide and sign off, comma-separated | **Asked, never inferred** | created |
| Engineer | Who builds it; "not yet assigned" is fine until ready | **Asked** | ready |
| Context | Link to the source: PRD, Slack thread, Confluence, parent ticket | The source the user names | created |
| Decision | Who decided what, when; who signs off | Asked with the stakeholder | created |
| Acceptance criteria | `- AC1 …` bullets, two or more. Technical wording allowed after kickoff | Drafted, stakeholder confirms | ready |
| Repo | The repository | **Engineer, at kickoff** | kickoff |
| Affected paths | Files or folders the work touches | **Engineer, at kickoff** | kickoff |

## Sections

```
PR: [add PR]   Test Branch: [add link]   Branch: [add name]

## 1. Problem
As a <role>, I need <capability> so that <outcome>.
Today: <what happens now, who it hurts, how often or how much>.

## 2. Scope
In scope: <flows, pages, entry points that change>
Out of scope: <adjacent flows that do NOT change, named explicitly>
At risk: <existing behaviour that must keep working, only if a shared flow is touched>

## 3. Pages & Roles
| Page / entry point (path) | Roles that see or do this | Roles explicitly excluded |
|---|---|---|

## 4. Pre-conditions & Test Data
- Settings, flags or org config:
- Example record or environment link:
- Known environment limits:

## 5. Acceptance Criteria
Same numbers as the header. A change after Ready to Develop edits both and adds a change-log row.

**AC1** <the header's AC1 in plain language, for QA and product>

**AC2** <…>

## 6. Design, Links & Decisions
Figma: <frame>   PRD/Epic: <link>   Related: <tickets>
| Date | Decision or open question | Owner | Status |
|---|---|---|---|

## 7. Change log
| Date | Change | Added / Removed / Changed | Requested by | ACs affected |
|---|---|---|---|---|
```

The PR panel's placeholders may stay as they are: the check doesn't require them, and Baton records a ticket's pull
requests itself.

## Rules

1. **ACs live in two places with the same numbers.** The header is for agents, section 5 for people. After kickoff the
   header may be more technical, and section 5 may be a shorter summary; the two must not conflict.
2. **No Open decisions from ready on.** An unknown becomes a decisions row with an owner, never a placeholder.
3. **After Ready to Develop, every requirement change edits the header AC and section 5 and adds a change-log row.** A
   comment alone doesn't count.
4. **A product ticket says what and why, never how**: no Repo, Affected paths, file names, code, blast radius or fixes. A
   fix the PM suggests becomes an Open decision for the engineer.
5. **Kickoff fills in the brief, on the same ticket.** The description stays as product wrote it. No child ticket,
   except for work across several repos or engineers.
6. **Aim for under ~800 words** in sections 1–7. The header doesn't count.

## Sections by type

| Section | product / engineering | data | spike |
|---|---|---|---|
| 1. Problem | Required | Required: who consumes it, why | Required: the question |
| 2. Scope | Required | Required | Required: what not to investigate |
| 3. Pages & Roles | Required | If needed | — |
| 4. Pre-conditions | Required | If needed | — |
| 5. ACs | Required | Required: columns, row counts | Deliverable instead |
| 6. Decisions | Required | If needed | Required |
| 7. Change log | Once dev starts | Once dev starts | — |

A bug has none of these sections: it follows [Bug tickets](#bug-tickets).

Optional modules, added only when needed (from Olga's template): **Business rule & definitions** (logic, permissions,
money), **Copy** (exact UI, error or email text), **Data spec**, **Spike** (question, timebox, deliverable),
**Migration / one-time script**. Put them after section 4.

## Bug tickets

Since rubric-version 6 (MD-3431), a bug follows Olga Bronin's QA bug template, section 7 of the
[template review](https://facilitron.atlassian.net/wiki/spaces/ProductDevelopmentRequirements/pages/4401528833)
(v10, Nov 20 2026), as Ian decided on Nov 20 and Nov 24 2026. A bug has **no metadata header**: no Done,
Intent, Stakeholder or Engineer, and none of the numbered sections above. It comes in two variants:

- **Bug**: found on PROD. Filed in BUGS, issue type Issue.
- **Dev Bug**: found on a PR, dev or stage. Filed in SR, issue type Dev Bug.

`rubric-lint.sh` grades a bug against this template ([ticket-rubric.md](ticket-rubric.md), "Bug tickets").

### The template as written

Olga's copy-paste template, unchanged:

```markdown
Title: [FE|BE] Area > Page: what's wrong
Jira fields: Environment (multi-select) · Priority

PR: [add]   Test Branch: [add]   Branch: [add]

URL:
Role & account:
Browser / device (optional: browser / app + device / API):

Pre-conditions & test data:
- Settings or config:
- Example record(s):

Steps to reproduce:
1.
Actual:
Expected:            Source:
Evidence:
Frequency (optional):
Technical notes (optional):

--- Bug (found on PROD) ---
Reported by / customer / ticket:
Impact (optional now, required before resolving):
Workaround (if it exists):
Since when (if known):
Data fix needed (if any):
Also on staging? Y / N / Not checked

--- Dev Bug (found on PR / DEV / STAGE) ---
Found in (ticket / PR) + AC violated:
Also on master / prod? Y / N / Not checked
Release blocker? (optional, human decides)
```

### Core template (all bugs)

Req: required. Optional: fill when known. If needed: add when it applies. —: leave out.

| Field | Req? | What to write | Example |
|---|---|---|---|
| Title | Req | [FE\|BE] Area > Page: symptom (the symptom, not the cause) | [FE] Site Manager > Pending: Facility column no longer shows the site |
| PR / Test Branch / Branch | Req | Placeholders; dev fills them | — |
| Environment (Jira field) | Req | Multi-select dropdown: Prod / Staging / Dev / PR. Page URL goes in the description. | Prod · /manager/organizations/org_pending_reservations/cisd75019 |
| Priority (Jira field) | Req | Existing Priority field | High |
| Role & account | Req | Role · org/district · user email if relevant | Facility Admin · Coppell ISD |
| Browser / device | Optional | Browser, app and device, or API | Chrome · FIT iPad app · API |
| Pre-conditions & test data | Req | Settings or config needed; example record ID + link (note if the data may change) | Reservation HM5KRGT5FJMY · renter in an external rate category |
| Steps to reproduce | Req | Numbered, from login | 1. Open RDP → Change Renter 2. Pick external renter 3. Recalculate: Yes |
| Actual | Req | What happens, with exact error text and any console or network error | Modal element with ID "updateErrorModal" not found. |
| Expected + source | Req | What should happen, citing AC / PRD / Figma / current prod behavior. If unknown: "Expected TBD — @PM"; don't guess. | Rate Category (Reservation) updates to the renter's category — source: Admin Dashboard behavior |
| Evidence | Req | Screenshot, Loom or FullStory link with timestamp | FullStory at 2:00 and 2:37 |
| Frequency | Optional | Always / intermittent (x of y) / only for a specific org or data | Always for Steele Canyon; not reproduced on NEWS |
| Technical notes | Optional | Extra context if found: the code causing the issue, DB state, logs. Short and verified, not pasted AI analysis. | available_fund is set after a failed refund-verify call, so Bounce stops rendering (facilitron.manager.payments.js ~L1080) |

### Extra fields by bug type

| Field | Bug (found on PROD) | Dev Bug (found on PR / DEV / STAGE) |
|---|---|---|
| Reported by / customer / support ticket | Req: one line, no email paste | — |
| Impact (# users or districts, money or data at risk) | Optional at creation · Req before resolving | Optional |
| Workaround | If needed: if it exists | — |
| Since when / suspected release | If needed: when known | — |
| Data fix needed (records to correct) | If needed | — |
| Found in (ticket or PR) + AC violated | — | Req |
| Also on another environment? Yes / No / Not checked | Req: reproduced on staging? | Req: also on master / prod? (decides scope) |
| Release blocker? | — | Optional: set by a human, never by the agent |

Removed after QA review: Already tried, Developer Role, Severity (Priority is used instead).

### Rules

- Pick the type by environment. Found on PROD → Bug. Found on PR / DEV / STAGE → Dev Bug.
- One bug per ticket. A single table of small UI polish items is fine (SR-6086).
- No empty template fields. Fill in "N/A" or delete the line.
- Expected. If it's unknown, set the ticket to Clarification and tag the PM.
- Agent-created bugs start in Submitted. The agent never sets Release blocker.
- Impact before resolving. Fill Impact on a Bug before it moves to Fixed / Done.
- Leave out of the description: email threads (summarize in one line and link), QA retest plan (QA owns), Agents
  section. Code or DB context goes in Technical notes, kept short.

### How the plugin files a bug

What changes between the template above and the ticket in Jira (decisions of Nov 24 2026):

- **The title is the Jira summary**, not a line in the description. `[FE/BE]` marks a bug in both.
- **The `Jira fields:` line goes.** Priority is Jira's Priority field: Medium when the reporter gives none.
  Environment is written in the description as `Environment: <Prod, Staging, Dev or PR>`, right after the PR line,
  while the Environment field (customfield_11350) is not on the BUGS and SR create screens. The Jira field stays
  blank, and filing never fails because of it.
- **Keep one variant**: its divider line and its fields. Delete the other variant's block.
- **One field per paragraph.** Put a blank line between fields, and after the last step. md-to-adf joins
  consecutive lines into one paragraph, and the fields then run together in Jira.
- **`tools/ticket/file-bug.sh` files it**: a Bug in BUGS (it also needs the BUGS Components, Browser and URL
  fields), a Dev Bug in SR, with the Priority, then moves it to Submitted. It has no way to set Release blocker.
