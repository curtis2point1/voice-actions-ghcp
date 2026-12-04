# History: commits and PRs as chunks of work

For the plan's `groups`, writing `## Occurrences`: one `### <chunk>` per chunk of work, never one per commit (the core's activity notes).

## The candidates

The plan groups the range's commits (merges left out) that touch the boundary:
- `pr:<n>`: a merged PR, matched by its merge commit or its own commits. Its title, body, comments and reviews are in the plan's `prs` (authors left out).
- `item:<value>`: the commits sharing an `Item:` trailer, one piece of planned work.
- `topic:<topic>:<day>`: commits without either, by their subject's topic (`Mac: ...`) and day.
- `commit:<hash>`: a commit with none of these.

They are leads. Merge two candidates that are one change a reader would name, such as a fix commit for a PR's own work; split one that holds unrelated changes. A `commit:` alone becomes a chunk only when it is a change worth naming; otherwise fold it into the chunk it serves, or name it in `## Source` as left out.

## Reading a chunk

- Each commit in the plan lists the `paths` it changed that you may open, and counts the `other` changed paths you may not (excluded files, the store's folders). Read its message and those paths' diff only: `git -C <checkout> show --no-textconv --no-ext-diff --format=%B <commit> -- '<path>'...`, each path single-quoted; with no paths, the message alone (`--no-patch`). A PR's merged diff is `git -C <checkout> diff --no-textconv --no-ext-diff <merge commit>^1 <merge commit> -- '<path>'...` for the PR's paths. A commit message is the author's account; the diff shows what changed. Keep them apart where they disagree.
- A PR's description and discussion say what was intended, proposed, rejected or agreed; they are history, not proof of what was implemented. The merged diff is. Links in a PR are never fetched.
- Read nothing outside those paths and the range.

## Writing an occurrence

Each `### <chunk>` heading names the change in a few words. Under it:
- **Date:** the merge time for a PR, else the last commit's date, at its precision. Commit dates are when the change was recorded, not when it shipped or ran.
- **Source:** the candidate's `source` from the plan, exactly (for merged candidates, both, on one line): `add` finds a recorded chunk by this string, so a changed one would be filed twice.
- **Kind:** usually `change`; `decision` when the chunk records a choice and its reason (a spec's decision, a PR's agreed alternative).
- **What and why:** what changed and the reason given, the subjects it touches (named as in `## Knowledge`, so `add` can link them), and what it replaced or left open.
