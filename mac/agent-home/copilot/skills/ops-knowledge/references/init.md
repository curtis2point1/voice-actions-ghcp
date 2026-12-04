# Init: create a store

Only on request: no other action creates a store, and a missing one is never made as a fallback.

1. **The root.** `init <root>` takes it as given. With none, the current repo's: its `.fd-docs.yaml` `root:` when there is one, else `<repo>/docs`. Outside a repo, a root is required. Never the repo's own top folder. The parent folder must exist.
2. **Run it:** `uv run --no-config --no-project --with pyyaml python -I ~/.copilot/skills/ops-knowledge/scripts/docs.py init [--root <root>]`. It makes the missing ones of `entities/`, `activity/`, `inbox/` and `archive/`, each with an empty `.gitkeep` so git tracks it before it holds a note. It changes no existing file, reads none, and refuses a path of the wrong type before writing anything. For a root other than `<repo>/docs` inside a repo, it writes `.fd-docs.yaml` naming it, last, and refuses one that names another root. A second run changes nothing. It prints what it created and what was already there; after a failure, it names what it made, with no rollback.
3. **The store's rule.** Add the rule file for the agents that work in the repo, so a session that opens a store file gets the store's rules. Its globs name the four folders only, never all of `docs/`, so human docs beside them keep their own rules. For a root other than `docs/`, edit the globs to match.
4. **Commit** by path with `ops-commit`: the four folders' `.gitkeep` files, any `.fd-docs.yaml`, and the rule file. Never force-add an ignored store; a private store stays uncommitted, and the report says so.

Report the root, what was created and what was there already. `init` places no knowledge: an existing folder's files gain no standing by it, and nothing is migrated.

## Adding the rule

Copy `assets/fd-docs.instructions.md` to the repo's `.github/instructions/fd-docs.instructions.md`, unless an instruction file there already covers the store, which you then leave as it is and mention.
