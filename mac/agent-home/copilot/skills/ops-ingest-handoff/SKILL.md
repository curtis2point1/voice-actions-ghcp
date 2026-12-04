---
name: ops-ingest-handoff
description: "Validate, publish, complete, reset or archive one knowledge handoff, the Markdown file a connector writes into a store's inbox/ and ops-knowledge add places. Use when a connector publishes a handoff, when add records a store as placed or archives the handoff, or when a handoff must be reprocessed. Not for reading sources, placing knowledge or reading a store."
---

# Knowledge handoff

A handoff is the one file a connector hands to `ops-knowledge add`. Its format is the knowledge core's: read [the core](../ops-knowledge/core.md), "The handoff", first. This skill holds its lifecycle, through one helper; [the contract](references/contract.md) has the commands.

| Action | What it does |
| --- | --- |
| `validate` | Checks one handoff's front matter and body, read-only, and returns its `stores`, `placed`, `pending`, `archive_eligible` and a `snapshot` token. |
| `publish` | Writes a new handoff into the store's `inbox/` under a new name, never over a file, with `placed: []`. |
| `complete` | Records one store as placed, after `add` placed it and its checks passed, or after a full assessment found nothing to place. |
| `reset` | On an explicit request to reprocess: returns an archived handoff to `inbox/` and clears `placed`. |
| `archive` | Moves a handoff to `archive/` once `placed` equals `stores` (at once for `stores: []`). |

Rules:
- One handoff, one existing store (`ops-knowledge`'s root, which the helper never chooses or creates). The helper finds no handoffs and follows no pointer in one.
- Before publishing, check the body against the core: everything a store needs is in it, explanations whole, observed apart from reported, and event, observation and deadline times apart. The helper checks the format only, never the content.
- A failed, blocked or partial placement completes nothing, even if some writes were saved. Never record `no-qualifying-output` to cover unfinished work.
- Each mutating action takes the token the last action returned, and refuses on any change since. If only the other store's completion changed the file, validate again for a fresh token; never place twice.
- An edit after placing doesn't reopen the handoff: only `reset` does, and reset keeps what was placed (`add` reconciles, never duplicates).
- On any refusal, stop that action and report it with the file's path; never repair a handoff by hand or overwrite one.
