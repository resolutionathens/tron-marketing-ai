# Description template — base shape and a worked example

## Contents

- [Pilot types](#pilot-types)
- [Base template](#base-template)
- [Worked example](#worked-example)

## Pilot types

Since rubric-version 5, `product`, `engineering`, `data` and `spike` tickets follow the pilot
template, [tools/ticket/pilot-template.md](../../../tools/ticket/pilot-template.md), instead of the base
template below. Copy its shape exactly:

- The fenced metadata header holds `Done`, `Intent`, `Type`, `Deliverable type`, `Stakeholder`,
  `Engineer`, `Context`, `Decision`, then (engineering's tickets, once known) `Repo` and `Affected paths`,
  then `Acceptance criteria:` with bullets numbered `- AC1 …`, `- AC2 …`.
- Then the PR panel line and `## 1. Problem` to `## 7. Change log`. Section 5 repeats the criteria as
  `**AC1** …` with the same numbers; section 6's table holds decisions and open questions, each with an
  owner.
- Fill only what a source grounds. `Stakeholder` comes from the ticket or the user, never from a source's
  author, the reporter or the assignee. Leave a field empty rather than filling it with a guess: the lint
  names the gap for the ticket's stage.
- `engineering`: the template above is the brief, attached as `<KEY>-engineering.md`; the description is the
  people summary (`**Done:**`, `**Intent:**`, `**Stakeholder:**`, `### Problem`, `### Scope`,
  `### Acceptance criteria`, and the line pointing to the attached engineering file).
- `product`, `data`, `spike`: the template above is the description.
- A bug follows neither this shape nor the base template: it is QA's bug template, the "Bug tickets" section of
  [tools/ticket/pilot-template.md](../../../tools/ticket/pilot-template.md) (rubric-version 6).
- The `Destination repo:` line described below is part of the base template, not the pilot template. How
  Scout routes a pilot ticket is tron-os's to settle (MD-3403); until then a pilot ticket's `Repo:` is its
  repository signal, and a product ticket has none before kickoff (pilot rule 4).

The worked example below shows the version 4 marker block for an engineering ticket. Its content maps onto
the pilot template the same way: `Repo`, `Affected paths` and the criteria go in the header, the context into
sections 1 and 2, and the implementation notes into section 4 or the brief.

## Base template

The base shape is the shared [ticket rubric](../../../tools/ticket/ticket-rubric.md)'s machine
header: a fenced code block of `Key: value` markers (the spine plus the section markers for the
ticket's `Type`), exactly as `tron:create-ticket` writes it. Human prose sections follow, adding
enrich-only context the rubric doesn't carry (source links, richer implementation notes). Keep it
practical and implementation-ready.

````markdown
# <Action-oriented title>

```
Done: <one-line concrete deliverable>
Type: design | content | campaign-asset | cms   (pilot types: see above)
Deliverable type: <value from the rubric's table for this Type>
Context: <link to the brief / Figma / folder / draft that grounds it>
Decision: <due date, sign-off owner, hard constraints — if known>
# Add only when a source establishes the desired user or system outcome:
# Intent: <one sentence describing the outcome, not the implementation>
<the section markers for this Type only — see the rubric's work-type tables>
```

## Context

<Short explanation of what this ticket is for and the goal it serves. Pull the "why" from the parent epic or campaign when there is one.>

## Sources

- <Source label>: [<url or location>](<url>) — <one-line note on what it is>
- Destination repo: `<repo if known>`
- Destination path or route: `<path or route if known>`

## Implementation notes

1. <Concrete first step.>
2. <Schema, component, asset, PDF, or routing guidance.>
3. <QA or verification guidance.>
````

Add only the sections a ticket needs. For content/SEO work, add a `## Source SEO fields` section
with meta title, meta description, and slug. For a Figma-driven ticket, list the Figma file, the
page being replaced, and the asset location under `## Sources`. For a marketing-pages landing
page or content ticket, add the existing-page search result (match or no match) under
`## Sources`, in the form the `tron:jira-source-discovery` skill hands it over (that skill's
SKILL.md documents the search and its output). Do not include empty sections.

The rubric's `Acceptance criteria:` marker (inside the fenced header, for engineering tickets)
is the ticket's acceptance criteria — do not duplicate it in a second prose section below.

### `Destination repo:` / `Destination path or route:` — kept alongside the rubric markers

These two lines under `## Sources` are enrich-only, not part of the rubric: they predate it and
`tron-os`'s dispatch router (`lib/triage.ts`) still greps the literal `Destination repo:` marker
to route work to the correct repo. The rubric's own `Repo:` marker (inside the fenced header,
engineering tickets only) is the rubric-lint-visible signal; `Destination repo:` is layered on top
for tron-os's existing grep. When the destination repo is known, emit both — the rubric's `Repo:`
marker in the header and `Destination repo:` under `## Sources` — exactly as shown above. Do not
paraphrase `Destination repo:` into a different heading (e.g. `## Repo / implementation guidance
(marketing-pages)`) or fold the repo name into prose elsewhere instead; it is a fixed,
machine-parsed line and a paraphrased heading will not match tron-os's grep.

`Destination path or route:` is a single backtick-wrapped value, not a list — when a ticket has
more than one affected path, that is what the rubric's own `Affected paths:` marker (inside the
fenced header, engineering tickets only) is for. For an **engineering** ticket, `Affected paths:`
already carries the path detail, so omit `Destination path or route:` entirely rather than
duplicate it. Emit `Destination path or route:` only for a **design** or **content** ticket, which
has no `Affected paths:` marker of its own, and give it one value (the single landing route or
path, not a list).

## Worked example

For a webdev or navigation ticket sourced from a linked Figma design, the enriched description
looks like this:

````markdown
# Add Tickets to the product dropdown and footer

```
Done: Add a Tickets entry to the Product dropdown and site footer
Type: engineering
Deliverable type: pr
Context: <figma url with node-id>
Decision: Ian signs off; no due date
Intent: Visitors can find the Tickets page from either primary navigation surface
Repo: <app repo>
Affected paths: components/ProductDropdown.vue, components/Footer.vue
Acceptance criteria:
- Tickets appears in the Product dropdown and links to the new on-site Tickets page
- Tickets appears in the footer and links to the same route
- No remaining links point at the old HubSpot Tickets page
```

## Context

Part of migrating the Tickets landing page from HubSpot to facilitron.com (parent campaign MCR-321). Once the page exists, it needs entry points: an item in the Product dropdown and a link in the site footer.

## Sources

- Figma design: [Product Pages — Tickets](<figma url with node-id>) — build the page and nav entries to match (from linked MCR-346).
- Page being replaced: <hubspot url> — current Tickets content and layout reference.
- Assets: ImageKit `/product/ticketing` folder.
- Destination repo: `<app repo>`

## Implementation notes

1. Add a Tickets entry to the Product dropdown component, matching the placement in the Figma design.
2. Add a Tickets link to the site footer in the product/links column.
3. Point both at the new Tickets route, not the HubSpot URL.
````
