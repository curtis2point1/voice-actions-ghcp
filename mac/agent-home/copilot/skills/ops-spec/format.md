# Spec format

The format of a spec and the rules for writing and changing one. This file is the whole format: do not open another spec to copy its shape or length.

## Where specs live

`specs/<name>.md` at the repo root, for the spec's whole life: a finished or cancelled spec stays where it was made, and its `status:` says it is finished. In a repo that has one, `specs/archive/` is a closed folder of specs finished before 2026-11-18; nothing moves into it or out of it. If the repo's instructions name another place, use that. Names are short, lowercase and hyphenated.

## Finding a spec

List the live specs (`draft`, `ready` or `in progress`, in either folder) from their frontmatter instead of reading their bodies:

```bash
rg -l -g '!README.md' '^status: (draft|ready|in progress)$' specs/ | xargs -r rg -H --no-heading -N -m 3 '^(description|status|updated):' | sort
```

To include finished and cancelled specs, list every spec's frontmatter: `rg --no-heading -N -m 3 -g '!README.md' '^(description|status|updated):' specs/ | sort`.

When a request names a spec, match the name against the file names in `specs/` and `specs/archive/`, ignoring case, with or without `.md`. With one match, use it and say which. With several or none, ask the user to pick from the live specs.

## Frontmatter

```yaml
---
description: One line saying what the work is.
status: draft
updated: 2026-11-09
---
```

| Status | Meaning |
|---|---|
| `draft` | Being written or refined; not yet agreed |
| `ready` | A session with no prior context could carry out the work from the file alone, stopping only at steps marked `Needs approval`. The user has confirmed this |
| `in progress` | Execution has started |
| `done` | The expected outcome is met and checked, apart from checks left to the user |
| `cancelled` | The user stopped the work before it was finished |

## Sections

Five sections are required, with `Start here` first and `Progress log` last:

```markdown
# Title

## Start here

Written for a session with no prior context.

- **Where it stands (YYYY-MM-DD):** ...
- **Next action:** ...
- **Watch out for:** ...

## Purpose

Why the work is being done.

## Expected outcome

What will be true when it is finished, as checks that can be run or observed.

## Key steps

1. [x] A finished step (2026-11-08)
2. [ ] The next step
3. [ ] A step that releases the change. Needs approval: push

## Progress log

- 2026-11-09: One line for each change in where the work stands.
```

Add any of these between them, only when it has something to say:

| Section | What it holds |
|---|---|
| `Scope` | What is in and what is out |
| `Decisions` | Decisions the user has made, with the date, and any still open |
| `Deferred` | Things found along the way and left out of this work |
| `References` | Files, commands and related specs |

## Reserved actions

A reserved action is one that needs the user's specific approval. The repo's instructions say which actions those are. Where they do not, treat these as reserved:

- pushing, deploying or releasing
- writing to production data or an external service
- anything that spends money
- anything that is hard to undo, such as deleting data or rewriting Git history

## Rules

- **State at the top, history at the bottom.** `status` and `Start here` say where the work stands now. The progress log says how it got there and is only added to. Keep all three, and `updated`, current whenever you change a spec.
- **A spec holds facts about the work, not rules for the agent.** It does not restate the repo's guardrails or commit rules. Where the two disagree, the repo's instructions win.
- **A step says what to change, where, and how to check the result.** Write each one for a session with no prior context. That sets the length: a spec is as long as its steps and decisions need, and a draft is as long as what is known.
- **Steps build a working version first.** Order them so the smallest version that works comes early and can be checked, with refinements after it. Leave out steps for scenarios nobody has confirmed.
- **Outcomes are checks.** Write the expected outcome so a session can run or observe it, not judge it.
- **A step that needs a reserved action says so.** It ends with `Needs approval:` and the action.
- **Approval is never stored as permission.** The progress log records what was approved and run, as history. A later session asks again.
- **Date anything that can go stale**, and use exact names and paths.
- **Commits name the spec** with an `Item: spec:<name>` trailer, as `ops-commit` describes, unless the repo has its own convention.

## When a spec ends

A spec ends as `done`, when its expected outcome is met and checked, apart from checks left to the user, or as `cancelled`, only when the user says to stop.

When a spec's last step is done, before its final review and checks, copy any detail in it that is still true and that a later change would need (a design reason, a measurement, a constraint) into the code's comments or the repo's docs, so the review and checks cover them; the spec keeps its text. Once closed, the spec is history and isn't kept current, apart from ticking checks left for the user.

Set the status and add a last line to the progress log saying what happened and, for a cancelled spec, why. The file stays where it is, so no link to it changes.

A spec is not kept open for testing that only the user can do: those checks are the user's tasks and don't block unless the user made one a blocker, as the user-level `ops-core.instructions.md` says under "Checks that need me". When that is all that remains, close it as `done`, leave those checks open where that section says, and say in the last progress log line what is left for the user to test.
