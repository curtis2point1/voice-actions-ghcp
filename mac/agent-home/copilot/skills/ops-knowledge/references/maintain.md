# Maintain: note, edit, resolve, rename

These change a store without a handoff, by the core's Place and Validate. `docs.py <op>` is the helper as the skill runs it:
- `docs.py save --entity <slug> --draft <file> --draft-sha256 <hash> --expected <current sha256 | absent> [--source <file>=<sha256>] --watch <slug>=<sha256>...`, watching every entity read for the draft. On drift, read again and reconcile; never take the new hash blindly.
- `docs.py note --id <YYYY-MM-DD-slug> --draft <file> --draft-sha256 <hash>`; it refuses an existing id, and `--expected <sha256>` rewrites only a note not yet committed.
- `docs.py check --entity <slug>... --note <id>...`: its `issues` fail, its `stale` list is reported.
- Validate: `check`, then a fresh `ops-reviewer` subagent given the check's `packet`, the grounding as data and a few questions it should answer; it reports findings by path and edits nothing. Fix through Place, then a new reviewer.

Each ends by committing by path with `ops-commit`, never force-adding an ignored store, and reporting the store and the saved and unsaved paths.

## note <what happened>

One occurrence told directly, or found in text supplied with the request.
- Need its date at the source's precision, its kind, the entities it is about (existing ones; never create an entity for a note), and a `source`: the conversation (`told 2026-11-21`) or the supplied file's path. Ask in your reply for what's missing; never invent a date.
- Search the entity's notes first (the core's Retrieval): a recorded occurrence is skipped, a corrected one gets `supersedes:`, a withdrawn one `retracts:`.
- Write it with `docs.py note`, then `docs.py check --note <id>`. A lone note needs no fresh reviewer unless it corrects or retracts another.

## edit <slug> <correction>

- Grounding first: the correction as supplied, or a file (`.md`, `.py`, `.sql`, `.ipynb`) read with `docs.py extract --source <file>`, which returns a notebook's cell sources only, never its outputs. Without grounding, ask; never invent the fact.
- Skip Capture. Reconcile the correction into the entity by the core's rules, and into the openings, summaries and incoming explanations it makes stale.
- Save with `--source <path>=<sha256>` for a grounding file, the absolute `path` and `sha256` that `extract` returned. Validate the changed entities, with the hubs and referrers `check` puts in its packet.
- A correction to an occurrence is a new note (`supersedes:`), never an edit of a committed note.

## resolve <flag paths> <decisions>

Open only the named candidates and flags in `inbox/capture-<run-id>/`. Apply the owner's decisions through Place, keep what they don't decide, and Validate the result. A decision grants no wider access and approves no rename, split, fold or deletion it doesn't name. Delete a flag only once its writes pass, then the staging folder when it's empty. If the flags held a handoff's last unfinished work, complete that store and archive the handoff with `ops-ingest-handoff`'s helper.

## rename <old-slug> <new-slug>

- Check the old entity exists and the new slug is free, then find every reference: `part_of`, wikilinks and Markdown links in entities, and notes' `entities`.
- Notes are append-only, so a slug that a committed note links can't be renamed. Say so, and offer instead a split or fold that keeps the old slug as a short entity that links the new ones.
- Preview the whole change (the new file, each updated reference, the old file's removal, an alias for the old name if fitting) and get explicit approval before writing.
- Save the new entity, then each updated entity with its guards; remove the old file only if its bytes are unchanged since read. Never overwrite a target made meanwhile.
- `check` the new entity and every changed one, then a fresh reviewer. After a failure, report the partial state; there is no rollback.
