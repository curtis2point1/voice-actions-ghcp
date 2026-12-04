# Add: place one handoff

`add` takes one handoff, a `.md` file directly in the store's `inbox/` (or `archive/`), and places it in each store it names and hasn't placed: entities, then activity notes, by the core's Capture, Place and Validate. Below, `docs.py <op>` is the helper as the skill runs it, and `handoff.py <action>` is `uv run --no-config --no-project --with pyyaml python -I ~/.copilot/skills/ops-ingest-handoff/scripts/handoff.py <action> --root <store> --file <handoff>`. `<store>` and `<handoff>` are the absolute `root` and `path` that intake returns (after a `reset`, the `path` it returns), so the commands work from any folder.

## Intake

`docs.py intake --file inbox/<name>.md` validates the handoff through `ops-ingest-handoff` (this skill's sibling folder, or `--handoff-bundle <folder>`), reading nothing else; its `--file` is relative to the store, or absolute. It returns `root`, `path`, `pending` (the stores still to place), `snapshot` (this run's token) and, while a store is pending, `text`, the body.
- Nothing pending: stop, nothing to do. A placed store stays placed until an explicit `reset`, even after an edit.
- An archived handoff with a store pending: intake refuses (exit 1), its error naming `root`, `path` and `snapshot`. Run `handoff.py reset --expect <snapshot>` with them, then intake again on the `path` reset returns.
- A missing handoff skill or `archive/` blocks `add`, not other actions.

Check the body against the core's handoff rules (whole explanations, observed apart from reported, times apart). Report a gap; never fill it from an original. Slugs or ids a producer proposes are only leads.

## Capture

From the body alone, as the core says, into a new `inbox/capture-<run-id>/` (check it's absent; never reuse one): an entity candidate per coherent subject while `entities` is pending, and an occurrence candidate per chunk of work while `activity` is pending. Keep the original candidates unchanged while you draft placements beside them.

## Place entities

One writer, one candidate at a time, hubs before detail.
- Identity first, with the core's searches; read plausible matches. A name in another entity isn't identity, and a type match isn't either. Add an alias only for a true other name. Same name, different subject: a qualified slug (`speech-queue-android`). Unsure: flag it in the staging folder, never merge.
- Reconcile by the core's rules, and rewrite collector or report text as prose the subject owns. Give each consequential explanation (wiring, variants, interfaces, failure behavior, rationale) one home, or record why it was left out. Update the openings and summaries a change touches, a hub's above all: `check` fails a hub whose opening is thin for its members.
- `verified` is the source's own as-of date from the handoff's `## Source`, never the read date. Keep the later of the entity's date and the handoff's, so an older source never moves it back.
- Save each with its guards:
  `docs.py save --entity <slug> --draft <file> --draft-sha256 <hash> --expected <sha256-or-absent> --source <handoff>=<snapshot> --watch <hub>=<sha256>`, with `--expected` the target's current SHA-256 (or `absent` for a new one) and a `--watch` for every entity read for it (its hubs, entities whose text you changed it against). On drift, read again and reconcile; never take the new hash blindly.

## Place activity notes

Then each occurrence candidate, as one note per chunk of work.
- Look for it first: the entity's notes, and `rg --no-ignore -l -F '<locator>' "$S/activity"` for its `source`. Recorded already: skip it. Recorded differently and the handoff corrects it: a new note with `supersedes:`. Withdrawn: `retracts:`. A reversal is a new occurrence whose body names the earlier note as `[[<id>]]`.
- `entities` links the entities it is about. When one doesn't exist yet: if `entities` is routed and the handoff explains the subject beyond a mention, place that entity first; else link the hub it belongs to when it is truly about that hub (a project's change); else flag it, which leaves `activity` unfinished.
- The id is the filing day plus a slug naming the chunk (`2026-11-21-one-player`), unique in the store; the helper files it in its month:
  `docs.py note --id <id> --draft <file> --draft-sha256 <hash> --source <handoff>=<snapshot>`. It refuses an existing id. To fix a note this run wrote and hasn't committed, add `--expected <its sha256>`; a committed note is never rewritten.

## Validate

`docs.py check --entity <slug> --note <id>`, each flag repeated for everything written. Its `issues` fail (links, membership, hub openings, notes' links, a changed committed note); its `stale` list is reported, not failed. Then start a fresh `ops-reviewer` subagent that saw neither Capture nor Place. Give it the check's `packet` files, the new notes, the handoff's key passages as data, and three or four questions they should answer (an overview, a condition or variant, an interface, when something was decided). Ask it to find what was dropped, distorted or misfiled, answer the questions from the packet alone, and report findings by path without editing. Fix through Place, then check again with a new reviewer. A reviewer that can't run means validation is incomplete; say so.

## Finish

- `handoff.py complete --store entities --outcome placed --expect <snapshot>`, then `handoff.py complete --store activity --outcome placed --expect <token>` with the `snapshot` that returned. Use `no-qualifying-output` only when a full assessment found nothing to place. A store with any flag, failure or unvalidated write stays unfinished.
- Once `placed` equals `stores`, `handoff.py archive --expect <token>` with the latest `snapshot`.
- Delete the staging folder unless a flag needs it.
- Commit by path with `ops-commit`, never force-adding an ignored store.
- Report the store, the saved entities and notes, open flags, `[conflict]` claims, the stale list, the reviewer's findings, and what is unfinished.
