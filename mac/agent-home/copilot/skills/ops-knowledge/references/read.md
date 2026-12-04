# Read: answer from the store

1. **The store.** Run the helper's `root` (with `--root` when given) and use the root it prints as `S`. Where the helper can't run (no uv or Python), resolve by the same rule by hand: `--root`; else the repo's `.fd-docs.yaml` `root:`; else `<repo>/docs` when it holds both `entities/` and `inbox/`; else `$(jq -r .home ~/.copilot/skills/ops-coordinator/personal-home.json)/docs`. Stop if that folder lacks `entities/` and `inbox/`: there's no store to read, and a read never creates one.
2. **The question.** Need a nonempty question. Note whether it asks what something is (entities), when or why something happened (activity), or both.
3. **Search** with the core's Retrieval commands, front matter first:
   - An exact subject: try `entities/<slug>.md`, then the term search over slugs, aliases and descriptions. Read the plausible matches to tell identity from a passing mention.
   - A broad question: start at a hub (a domain, project or system) or an overview, decision, goal or principle; its opening should summarise its members. A list of member names is no answer.
   - When something happened or was decided: the entity's notes, newest first, or the notes of one kind. Before citing a note, check it's current (the core's last command, or the helper's `notes --current`).
4. **Read** the opening (L1), then only the headings (L2) the question needs, and the definitions, variants and constraints they depend on. Read a larger passage at once when that's cheaper than many small reads. Follow a link only for a needed definition or constraint, usually one or two hops.
5. **Stop** once the question and its decisive caveats are covered, not as soon as a short answer is possible.

Never read `inbox/`, `archive/`, a handoff, or an original a pointer names. A miss means no match in this store, not that the thing doesn't exist; say so, and don't widen the search to other folders or repos.

## The answer

- Name the store (its root) and cite entity slugs and note ids for each claim.
- Keep apart what the store records, what you infer from it (with the assumption), and unresolved `[conflict]` claims.
- Give the dates the store has: a note's `date` at its precision, an entity's `verified`. Never substitute today's date or the read time. Cite a superseded or retracted note only as history, with what replaced it.
- Keep the caveats a claim carries: conditions, variants, unknowns. Don't turn a conditional or local guarantee into a general one.
- When the question needs more than the store holds, say what's missing.

Example: `/ops-knowledge read "Why does the speech queue play one reply at a time, and when was that decided?"` reads the `speech-queue` entity's opening and its decision notes, and answers with both, naming the store.
