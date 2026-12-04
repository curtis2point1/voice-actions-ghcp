---
name: ops-estimate
description: "Measured durations for time estimates. Use when asked how long work will take, or before giving any time estimate."
---

# Estimate

Instinct has run about twice too long for multi-step feature work, and on target or a little short for test runs and reviews. Estimate from measured times.

## Measured active times

voice-actions sessions, 2026-11-15 to 11-21: the median, and roughly the 10th to 90th percentile.

| Kind | Typical | Range |
|---|---|---|
| `android/tools/va.sh check` | 25 s | 10 s to 1 min |
| `va.sh install` to the Pixel | 5 s | up to 15 s |
| `mac/bin/test` | 5 s | 45 s with a fresh worktree's first build |
| `mac/test/speech-queue.sh` | 4.5 min | 3 to 6 min |
| `mac/test/copilot-hooks.sh` | 1 min | 40 s to 2 min |
| `mac/test/claude-hooks-compare.sh` (few runs) | 1 min | 25 s to 2 min |
| `mac/test/remote-speech.sh` | 40 s | 20 s to 1 min |
| `mac/test/visual.sh` | 2 min | 1.5 to 2.5 min |
| An `ops-reviewer` pass on a diff | 17 min | 7 to 24 min |
| A re-review of a fix | 13 min | 8 to 17 min |
| A spec ready test round | 16 min | 7 to 24 min |
| A worker's build, small: one concern, under 300 lines touched | 10 min | 3 to 25 min |
| Medium: one feature step, 300 to 1,500 lines | 30 min | 10 to 70 min |
| Large: a multi-part feature, over 1,500 lines | 1.5 h | 40 min to 2.5 h |

A worker's build runs to its commit, its own checks and review included; lines touched count tests and docs.

## Rules

- Estimate from the table, not instinct: split the work into rows and add them up.
- Give a range, from the rows' ranges.
- Leave out the user's own time (answering, a device check, listening), and say so: "about 30 minutes, plus your check on the phone".
- For multi-step feature work with no row, expect about half of what instinct gives. Don't pad each stage: padded stage tables missed by 2 to 13 times.
- Don't shorten test or review figures; those ran on target or long.

## Refreshing the table

Session logs are `${COPILOT_HOME:-$HOME/.copilot}/session-state/<id>/events.jsonl`, each line with a `timestamp`; the folder's `workspace.yaml` has the session's `cwd:`. A tool call runs from its `tool.execution_start` line to the `tool.execution_complete` line with the same `data.toolCallId`. Count calls that run the command, not ones that search for it, over the last week or so. A worker's build is its session's first to last timestamp, gaps over 30 minutes dropped. The table's rows were measured in other sessions, so measure a row from this Mac's sessions before leaning on it, then update the rows and the dates.
