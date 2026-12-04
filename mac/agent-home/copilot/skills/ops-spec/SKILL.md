---
name: ops-spec
description: "Create, refine or execute a spec, a file in the repo's specs/ folder that holds the state of one piece of multi-step work so any fresh session can carry it out. Use when the user asks to write or draft a spec, to refine one or check whether it is ready, or to execute or continue one, or runs /ops-spec. If the repo has its own spec skills, use those instead."
argument-hint: "[create | refine | execute] [spec name]"
---

# Spec

One lifecycle for multi-step work. The spec file holds the state, so the work survives a new session, a handoff or a delegation.

Request: $ARGUMENTS

## Modes

| Mode | What it does | Instructions |
|---|---|---|
| `create` | Drafts a new spec from what is already known. Does not interview the user | `create.md` |
| `refine` | Checks a spec against the repo and settles open questions until a fresh session could carry it out. Does not start the work | `refine.md` |
| `execute` | Asks for approval, then carries out the key steps in order and keeps the spec current | `execute.md` |

1. Pick the mode from the first word of the request, or from what the user asked for. With no mode and no name, list the specs with the query in `format.md` and ask what to do.
2. Read `format.md` in this skill's folder. It owns the spec format, how to find a spec, and what counts as a reserved action.
3. Read the file for the mode, in this skill's folder, and follow it. Do not read the other two.

## Rules for every mode

- The repo's own instructions outrank this skill: where specs live, what needs approval, when to commit.
- Never guess a name, path or value. Look it up in the repo or ask.
- Commit a spec change with the repo's commit skill if it has one, otherwise `ops-commit`, unless the repo's instructions, the user or the session's handoff withhold commits.
- A spec is for work that spans sessions, has several open decisions, or needs several approvals in order. For a small change, say so and do the work directly.
