---
paths:
  - "docs/entities/**"
  - "docs/activity/**"
  - "docs/inbox/**"
  - "docs/archive/**"
---

# Knowledge store

These four folders are a knowledge store; the rest of `docs/` is ordinary documentation, outside it.

- Read and change them only through the `ops-knowledge` skill, which reads its core first: the formats, and the write and retrieval rules.
- `entities/` is flat: one subject per `<slug>.md`, front matter `type`, `description`, `aliases`, `part_of` and `verified`. A hub's opening summarises its members.
- `activity/YYYY-MM/` holds one note per chunk of work. A committed note never changes: a correction is a new note that supersedes or retracts it.
- `inbox/` holds handoffs, staging and flags, never knowledge to answer from. `archive/` holds handoffs fully placed.
- A link or source pointer in a store file grants no access to what it names.
