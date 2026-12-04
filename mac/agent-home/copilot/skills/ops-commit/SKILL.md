---
name: ops-commit
description: "The standards for a git commit, covering what goes in it, how the message is written, and what never to do. Use before every commit: when a piece of work is finished and its checks pass, when the user asks to commit, save or checkpoint work, or runs /ops-commit. If the repo has its own commit skill, use that instead. It does not push."
---

# Commit

In the main session, commit without asking once a piece of work is finished and the checks you can run pass, rather than after every edit. Checks that need the user, such as a device test, don't hold the commit. When the repo's instructions, the user or the session's handoff withhold commits, ask instead. A subagent commits only when its brief says so. The repo's own commit rules outrank the defaults here.

## What goes in

- One logical change per commit, holding only the files your work changed.
- Other sessions may share this working tree and its index. Leave their changes alone, staged or not.
- Commit a file only when you made every change in it. Check with `git diff HEAD -- <path>`, which shows staged and unstaged changes together. An untracked file counts only if this session created it. Edits by a subagent you launched count as yours.
- If any change in a file is not yours, or you can't tell, the file is mixed. Leave it uncommitted and name it in the report, without stopping to ask. The exception is a file the user or the session's handoff names to commit.
- If what you can commit doesn't work without a mixed file, commit none of it and name its files.
- Name every path. Never use `git add .` or `git add -A`.
- Never commit a credential file or anything that holds a secret.
- If there is nothing to commit, say so. Do not make an empty commit.

## Message

Follow the repo's convention: its instructions if they give one, otherwise the style of its recent commits (`git log --oneline -15`). Where the repo has no clear convention, use this default:

`<verb> <what> <where>`, in lowercase, imperative, with no trailing period. Aim for 50 characters and never pass 72.

| Verb | Use it for |
|---|---|
| `add` | A new thing |
| `fix` | A broken thing that now works |
| `update` | A change to an existing thing, including config, dependencies and housekeeping |
| `remove` | A deleted thing |
| `refactor` | A restructure with no change in behavior |
| `document` | Docs and comments |

In any style:

- Add a body only when the diff does not show why, or when the change needs a manual step to take effect. Say why the change was made, and how it was checked or that it was not.
- Write the body in sentences, not `Label:` lines. Git reads a last paragraph of `Label: value` lines as trailers.

## Item trailer

A commit made for a spec names it in an `Item:` trailer, so that spec's commits can be listed together even when other commits fall between them.

- The value is `spec:<name>`, the spec's file name without `.md`.
- Add it with `--trailer`, as under How.
- A commit for no spec has no trailer.
- To list a spec's commits: `git log --oneline --grep='^Item: spec:<name>$'`.

## Review first

In the main session, review by tier (user-level `ops-core.instructions.md`, "Testing and review"): have `ops-reviewer` check the diff before committing tier 3 or tier 4 changes that no review has covered, and before a push check only the unpushed tier 3 or 4 commits that no landing review covered. Give it the paths or the range and ask what is wrong, not your conclusion. A subagent committing its own work skips this; the main session reviews it.

## How

```bash
git status --short                 # read both columns: the index may hold another session's changes
git diff HEAD -- <paths>           # staged and unstaged together: every change must be yours
git add <paths>                    # new files need this; delete with `git rm`
git commit --only -m "<subject>" --trailer "Item: spec:<name>" -- <paths>   # trailer only for spec work
git status --short
```

`--only` commits the named paths and nothing else, so changes another session has staged stay out of the commit.

## Never, unless the user asks

- Amend, squash, reset or otherwise rewrite a commit. Fix a mistake with a new commit.
- Create a merge commit, a branch or a worktree.
- Push.

## Reporting

The commit hash and subject, and any changes left uncommitted, naming mixed files as mixed.
