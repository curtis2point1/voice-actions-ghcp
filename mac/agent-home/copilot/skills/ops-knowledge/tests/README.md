# ops-knowledge's tests

From the folder that holds the skill (in voice-actions, `mac/agent-home/claude/skills`):

```sh
uv run --no-config --no-project --with pyyaml python -I -m unittest discover -s ops-knowledge/tests -q
```

`--no-project` keeps uv from syncing a project the current folder holds. Without uv, use Python 3.11 or later with PyYAML. The handoff tests use the sibling `ops-ingest-handoff`, and the retrieval tests need `rg` and `git`; none of them skips.

- `test_docs.py`: the root rule and init, the entity format, hubs, checks, guarded saves, extraction.
- `test_activity.py`: activity notes (the write, its refusals, the current view, append-only against git), the hub-opening and stale checks, the core's own `rg` commands run as written beside human docs, and which store a run uses, each agent's home file included.
- `test_handoff.py`: intake through the handoff skill, with the stores' routing.
- `test_budget.py`: the core's and each action's word budget, and the two store rules' one body.

These check structure and bookkeeping. Whether a placement kept a handoff's meaning is the fresh reviewer's check, not theirs.
