# The handoff helper

```sh
H=~/.copilot/skills/ops-ingest-handoff/scripts/handoff.py
uv run --no-config --no-project --with pyyaml python -I "$H" validate --root <store> --file inbox/<name>.md
uv run --no-config --no-project --with pyyaml python -I "$H" publish  --root <store> --source <staged.md> --name <name>.md
uv run --no-config --no-project --with pyyaml python -I "$H" complete --root <store> --file inbox/<name>.md \
  --store entities|activity --outcome placed|no-qualifying-output --expect <token>
uv run --no-config --no-project --with pyyaml python -I "$H" reset    --root <store> --file archive/<name>.md --expect <token>
uv run --no-config --no-project --with pyyaml python -I "$H" archive  --root <store> --file inbox/<name>.md --expect <token>
```

`--no-config` and `--no-project` keep uv from reading the current folder's config or syncing its project. Without uv, use Python 3.11 or later with PyYAML.

- `--root` is the store, holding `inbox/` and `archive/`. `--file` is a file directly in one of them, relative to the root or absolute; `validate` and `reset` take either folder, `complete` and `archive` only `inbox/`. `--source` is the staged file to publish; `--name` a lowercase-hyphenated `.md` name. No globs, symlinks, `..` or other folders.
- Front matter: exactly the lists `stores` and `placed`, each of `entities` and `activity` at most once, `placed` a subset of `stores`. Other keys may stay but nothing depends on them. The older `projections` and `completed_projections` are refused. The body must not be empty.
- Refused too: duplicate keys, YAML aliases, anchors, tags or merge keys, more than one YAML document, text that isn't UTF-8, and NUL bytes.
- Success prints JSON with `action`, `path`, `stores`, `placed`, `pending`, `archive_eligible` and `snapshot`; `complete` adds the `outcome` it was given, which it can't verify. A failure prints `action` and `error` on stderr, exit 1; bad arguments exit 2.
- `snapshot` is the file's SHA-256, a token for this run only: never store it in the handoff or a ledger. Pass the latest one to the next action.
- Writes take a lock on the store against other helper runs, recheck the file and folders before each step, keep the body's bytes and the other YAML values, publish and move without replacing anything, and name any partial effect (a file left in both folders, or returned to `inbox/` with old completion). An editor ignores the lock, so the rechecks narrow the race but can't close it.

Tests, from the repo that holds the skill: `uv run --no-config --no-project --with pyyaml python -I -m unittest discover -s <skill>/tests -q`.
