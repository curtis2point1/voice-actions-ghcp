# Knowledge management core

The rules every knowledge module follows; read it before the module's own reference.

Two stores: **entities**, durable knowledge, revised as knowledge changes; and **activity**, an append-only log of when things happened. Connectors bring a source in as a handoff, `ops-knowledge add` places it, and projections turn the stores into disposable outputs.

## The store

```text
<root>/
  entities/<slug>.md                      flat
  activity/YYYY-MM/YYYY-MM-DD-<slug>.md
  inbox/                                  handoffs to place, run staging, flags
  archive/                                handoffs fully placed
```

The root a run uses:

1. An explicit root: the action's `--root`, or one a repo's store config names (SKILL.md, "The helper").
2. Else the current repo's `docs/`, if it holds a store: both `docs/entities/` and `docs/inbox/`.
3. Else the home's `docs/`, the home repo `~/.copilot/skills/ops-coordinator/personal-home.json` names (`jq -r .home`).

Every `read` and `add` reply names the store used. Only `ops-knowledge init`, when asked, creates a store. `docs/` also holds human docs, so every read and write stays inside the four folders.

## Entities

`entities/<slug>.md`: one coherent subject, never one claim. The slug is lowercase and hyphenated, unique in the store, and frozen; a rename is an explicit action.

```markdown
---
type: system
description: "Speech queue: plays every reply in turn, never two voices at once."
aliases: ["voice queue"]
part_of: ["[[mac-voice]]"]
verified: 2026-11-21
---
Opening: purpose, main behavior, decisive limits, links to detail.
```

- `type`: person, team, system, dataset, metric, process, concept, domain, project, overview, decision, goal or principle. A new type is a change to this core.
- `description`: one line of about 150 characters, in likely search terms, with any decisive qualification.
- `aliases`: other names for this subject.
- `part_of`: its hubs, required unless it is a hub. Hubs are domains, projects, and systems with a substantive `## Components`. No self-membership or cycles.
- `verified`: when the facts were last confirmed against a source, the source's observation date, never the write date.
- Nothing else, but a goal's optional `parent_goals` and `supports` (goal links). One key per line and flow lists, so a line search reads them.

Levels: `description` is the abstract (L0), the opening the overview (L1), the sections the detail (L2). A hub's opening summarises its members well enough to answer a broad question; a member list is no summary. Each detailed claim has one home; summaries elsewhere link to it and keep its qualifications. Relationships are `part_of` and `[[slug]]` links in prose saying why; typed relations wait until a projection needs them.

## Activity notes

`activity/YYYY-MM/YYYY-MM-DD-<slug>.md`, one per chunk of work (a merged PR, a decision, a change a reader would name), never per commit. Its id is the file name without `.md`, unique in the store.

```markdown
---
description: "Speech queue moved to one player per Mac, ending overlapping replies."
date: 2026-11-21
kind: change
entities: ["[[speech-queue]]", "[[mac-voice]]"]
source: "app-repo 1a2b3c4..5d6e7f8"
---
What happened and why, with its qualifications, in a few lines.
```

- `date` at the source's precision: `2026-11`, `2026-11-21` or `2026-11-21T14:05-05:00`. Unknown is `date: unknown` plus `observed: <date>`. A month-only or unknown date files under the observed day.
- `kind`: decision, action, commitment, change, blocker or status.
- `entities`: one or more links, each to an entity in the store.
- `source`: a reference, never a fetch: a commit range, PR or document path, with its repo or folder.
- A correction is a new note with `supersedes: <id>`, a withdrawal one with `retracts: <id>`.
- Append-only: a committed note never changes, so `git diff` on `activity/` shows only added files.
- A note is current unless a later one supersedes or retracts it. A retracted note stays as a tombstone, so a re-ingest can't revive it.

## The handoff

One UTF-8 Markdown file, the only input `add` reads:

```markdown
---
stores: [entities, activity]
placed: []
---
## Source
What was read, its locator, when it was observed, what was covered and left out.
## Knowledge
Explanations by subject, whole, with conditions, rationale and conflicts.
## Occurrences
### <chunk of work>
Its date, its source locator, what happened and why.
```

- `stores` names the stores it feeds (either, both or neither); `placed`, those already placed, a subset.
- The body carries all a store needs; nobody opens the originals. Keep explanations whole, observed apart from reported, event, observation and deadline times apart.
- The producer proposes no slugs or note ids: placement owns identity.
- Lifecycle, by `ops-ingest-handoff`'s helper: `publish` into `inbox/` without overwriting, `validate`, `complete` a store once placed and checked (or once a full assessment finds nothing to place), `archive` once `placed` equals `stores`, `reset` to reprocess.

## Connectors

A connector brings in one kind of source: a repo, a vault's meeting notes, an inbox folder of documents.

- It reads one source unit (a repo range, a meeting note, a document) under its own rules: access, sensitivity, extraction.
- It publishes one handoff per unit through the handoff helper, routed to the stores its evidence feeds, grouping raw records into `## Occurrences`.
- It never writes a store, and never reads a store's four folders as a source, even inside its source (a vault holding the home store).
- It keeps its ledger and watermark outside the store, so a rerun takes only what is new.

## Projections

A projection turns the stores into an output, such as a brief or a month view.

- It reads only through the retrieval protocol: no sources, handoffs or `inbox/`.
- It writes one output to the path it is given, outside the store's folders, naming the store, the date generated, and the entities and notes it rests on.
- Each run regenerates it whole. Nobody edits it, and nothing reads it back as knowledge.

## Writing: Capture, Place, Validate

`add` places one handoff:

1. **Capture** from the handoff alone, reading no entity or note, so the store can't bias it. Produce entity candidates by subject and occurrence candidates by chunk of work, keeping rationale, qualifications, conflicts and unknown dates; passing mentions are not entities. Stage them under a new `inbox/capture-<run-id>/`.
2. **Place**, one writer, candidate by candidate. Search for identity before choosing a slug (Retrieval, L0), read plausible matches, and flag an uncertain one rather than merge. Place hubs before detail. Reconcile:
   - an equivalent claim is skipped;
   - a compatible refinement replaces if its caveats survive;
   - an explicit supersession replaces;
   - a merely newer date, or a contradiction without settled precedence, keeps both, marked `[conflict]`;
   - text missing from a reprocessed source retracts nothing.

   Set `verified` from the handoff's observation date, and update the openings and summaries a change touches. Before writing a note, search notes by `source` and `entities`: a recorded occurrence is skipped, a corrected one superseded. Write through the helper, which refuses a destination changed since read, and an existing note id. Before its commit, the run's own note is rewritten through the guarded save.
3. **Validate**: the helper's `check` (links, membership, hub openings, stale `verified`), then a fresh read-only context that saw neither Capture nor Place (the action's reference names the agent). Given the affected files, their hubs and referrers, and the handoff's key passages, it finds what was dropped or distorted and answers a few representative questions from them alone. Fixes go back through Place, then to a new fresh context.

Then `complete` each store placed, delete the staging unless a flag needs it, commit by path with `ops-commit`, never force-adding an ignored store, and report the store, saved paths, open flags and `[conflict]` claims. Partial work completes nothing.

## Retrieval

Reading needs only `rg`, run with `--no-ignore` since a private store may be gitignored. `S` is the store root.

**L0, front matter only,** then open only what the question needs.

```sh
# every entity's front matter
rg --no-ignore '^(type|description|aliases|verified):' "$S/entities"
# a literal term in slugs, aliases, descriptions (inside, so the path can't match)
(cd "$S/entities" && rg --no-ignore '^(aliases|description):' .) | rg -i -F '<term>'
# a hub's members; an entity's backlinks
rg --no-ignore -l '^part_of:.*\[\[<hub>[]|#]' "$S/entities"
rg --no-ignore -l '\[\[<slug>[]|#]' "$S/entities" "$S/activity"
# an entity's notes, newest first
(cd "$S/activity" && rg --no-ignore -l --sortr path '^entities:.*\[\[<slug>[]|#]' . | head -20 | xargs rg --no-ignore --sortr path '^(date|kind|description|entities):')
# the newest notes; notes of one kind
(cd "$S/activity" && rg --no-ignore --files --sortr path . | head -20 | xargs rg --no-ignore --sortr path '^(date|kind|description|entities):')
rg --no-ignore -l --sortr path '^kind: "?decision"?$' "$S/activity"
# is a note still current?
rg --no-ignore -l '^(supersedes|retracts): "?<id>"?$' "$S/activity"
```

**L1:** the matching hub's or entity's opening, up to its first `## `.

**L2:** its headings (`rg -n '^#{2,3} '`), then only the sections needed. Follow a link only for a needed definition or constraint, usually one or two hops.

**Answer** citing entity slugs, note ids and the store. Keep recorded knowledge apart from inference and unresolved conflicts, cite superseded notes only as history, and give `verified` and event dates, not today's. A miss means no match in this store. Stop once the question and its decisive caveats are covered.
