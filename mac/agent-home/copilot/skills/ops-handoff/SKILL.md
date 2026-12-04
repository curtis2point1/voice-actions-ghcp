---
name: ops-handoff
description: "Hand work to a fresh session, to continue the current decided work or to carry out a named task. Writes the prompt, then starts a new coordinator with it in a new Supacode tab (or replies with the prompt outside Supacode). Use only when the user runs /ops-handoff or clearly asks for a handoff, a handoff prompt or a prompt for a new session, or when a coordinator's Stop hook says to hand off because its context is too large. If the repo has its own handoff skill, use that instead."
argument-hint: "[task to hand off; empty = continue the current work]"
---

# Handoff

Write one prompt for a new session, then start that session with it (Output, below). Spend its words on what the next session has to do, and keep background only where it changes how that work gets done. Test each line: would the next session do the work worse without it?

Task from the user (blank if none; it may also be in the user's message): $ARGUMENTS

## Scope

- **No task given:** the prompt covers everything needed to continue the work this session has decided on: what is left to do, in order.
- **Task given:** the prompt covers that task only. Bring over what this session knows that bears on it, and leave out the rest of the session's state and next steps. If the words only adjust what to emphasize or leave out, write the continuation with those adjustments.

## The reader

The next session is as capable as you, on the same machine, and can read anything on disk. It has seen none of this conversation.

- **On disk: point to it.** Give the absolute path and what to look for. Do not restate file contents, diffs or plans it can read.
- **Only in this conversation: write it down.** This is what a handoff exists to carry: decisions and their reasons, what the user said they want or do not want, findings that took investigation, dead ends, exact error text, and commands or values that took effort to find.
- **Standing instructions: skip.** It loads the same `CLAUDE.md` files and skills.
- **Session shorthand: expand.** Names coined here, and references like "as discussed", mean nothing to it.

## Before writing

- If this session changed files in a Git repository, run `git status --short` and `git branch --show-current` there, so the branch and uncommitted work are reported as they are, not as remembered.
- If the work is under a spec, bring the spec up to date first, and commit it if commits are allowed. The spec holds the state, so the prompt points to it and adds only what the spec does not hold.
- Do no other investigation, do not start on the next steps, and do not narrate this preparation.

## What the prompt contains

Write these parts in this order, and leave out any that would be empty.

1. **Goal.** What to achieve and why, in one to three sentences, and where the work lives: the absolute repo path and the branch.
2. **Context.** Only what the steps depend on: purpose, the user's stated preferences that bear on the work, and constraints. Enough to settle small ambiguities without asking. This is not a summary of the session.
3. **Decisions already made.** Each with a short reason, plus the options rejected, so they are not reopened. Say whose each one is: the user's decisions are settled; the previous session's are open to revision.
4. **Current state.** What is done and how it was verified, keeping checked apart from assumed; what is half finished; what is uncommitted or unpushed; dead ends worth not repeating. Omit for a task not yet started. When continuing the current work with workers still running, list each one (name, id, branch, report path), and tell the next session how to follow each, as "Workers in the prompt" below says, since they will report to it from now on.
5. **Steps.** The largest part; do not compress it. Numbered, in order, specific enough to execute: exact file paths, commands, names, values, and what done looks like. Flag any step that is hard to reverse or rests on an unverified assumption. Say where the handed-off work ends.
6. **Done when.** The checks that must pass and what to report at the end. Only checks the session can run, and any the user made a blocker, block it; name the others that need the user as open tasks for them, as the user-level `ops-core.instructions.md` says under "Checks that need me".
7. **Open questions.** Anything that is still the user's to decide, each tied to the step it blocks, with an instruction to ask before that step and to carry on with the rest.
8. **Authorization.** State that the prompt is the user's permission to carry out the steps above without asking again. Then name the exceptions, as below.

### Workers in the prompt

A worker runs in this session's process and ends when its tab closes, so none moves to the next session. While a worker of yours is busy, don't hand off yet (the `ops-coordinator` skill's "Waiting for a report"); a worker that already reported is part of Current state, with its report's path.

## Authorization

- The prompt authorizes the steps it lists. The next session does not ask again for those.
- An action the repo's instructions reserve for a specific request, such as a push, a deploy or a write to production, is not covered. Mark each such step as needing the user's approval in the new session (in its tab, or, in a coordinator session and for anything but a push, relayed there by the Orchestrator as the coordinator prompt's "Relayed approvals" says), even if the user approved it in this one.
- For other actions the user limited in this session, such as spending or device changes, say what was and was not authorized. Do not grant anything the user has not granted.
- Commits are allowed by default (`ops-commit`). Mention them only if the user withheld them, or named mixed files to commit.

## Writing it

- Address the next session as "you" and refer to the user in the third person.
- Use absolute paths and exact identifiers: commands, error text, names, values.
- Use only real values from the session, the code or tool output. Mark anything unverified as unverified.
- Leave out the session's history; the reader needs the state and the path forward.
- Never include credentials or other secrets; say where they are configured.
- Length follows the work: a few short paragraphs for a simple continuation, more for multi-step work.

## Output

If there is nothing to hand off, or the task is too unclear to write a usable prompt, say so in one line and stop.

### The prompt

- It is the prompt and nothing else: no preamble, no closing remarks, no notes to the user, and no code fence around it.
- Plain text: short labeled sections, plain paragraphs, and numbered or dashed lists. No tables, no bold and no nested formatting.

### Launch it

Launch only when all of these hold; otherwise your reply is the prompt, as the end of this section says:

- This is the tab's main session, not a subagent or a worker. A subagent or a worker runs inside the tab's own process with its environment, so the Supacode test below can't tell it apart; it returns the prompt to its caller.
- The user asked for this handoff in this turn. This also holds when this turn's prompt is the voice's hook asking for it, a prompt that opens "This session's context is past … thousand tokens. Hand off now".
- The invocation did not ask for the prompt only ("prompt only", "don't open a tab").

Then start the next session yourself, as a coordinator in a new tab in the background, so focus stays where the user is and a take they are recording never lands in the new tab:

1. **Check and name it**, with one shell call and no other reads or checks:

   `/usr/bin/python3 -I ~/.copilot/skills/ops-handoff/names.py [--continue] [--name '<given name>'] [--short '<short name>'] [--row <ID>]`

   - `--continue` only when continuing the current work: it looks up this session's own name, for its counter and for step 4.
   - `--name`: a name the user gave in the invocation, which wins.
   - `--short`: a short name for the work, such as "notif replies", used when no name was given and, continuing, this session has no chosen name. Pass it whenever no name was given.
   - `--row <ID>`: for a given task whose queue row this conversation names by its ID (`AO-14`); repeat it for each.

   It prints one JSON line:
   - `supacode`: the Supacode test (`$SUPACODE_SOCKET_PATH` and `$SUPACODE_WORKTREE_ID` are set, and `supacode` is on the PATH). With `false`, reply with the prompt.
   - `name`: the name to use as it is, which becomes the tab title and the new session's name: letters, digits, spaces and hyphens only, from the given name, else this session's own name with its counter bumped ("handoff 2" to "handoff 3", "handoff" to "handoff 2"), else the short name, bumped again while a live session's chosen name or any Owner in the home's `QUEUE.md` has it.
   - `prompt_file`: `$TMPDIR/ops-handoff-<yyyymmdd-hhmmss>.md`, expanded and free, for step 2.
   - `own`: this session's chosen name with `--continue`, else null, with `own_error` saying why.
   - `close`: with `--continue`, the shell line that closes this tab once it is closable (step 2, "Closing this tab"), or null, with `close_error` saying why.
   - `home`: the verified home from `ops-coordinator`'s `personal-home.json`, or null with `home_error`; with it, `queue` (its `QUEUE.md`) and `rows`, each row step 4 moves, as `{line, section, text}`: every In Progress and Blocked row whose Owner is `own`, and each `--row` ID's row outside Done and Canceled (`rows_closed` lists IDs found only there, `rows_absent` IDs it didn't find).
   - `taken`: the names already in use.

   Of the session folders it reads only lock file names, their pids, and `workspace.yaml`'s `name:` and `user_named`. If the call fails, the Supacode test hasn't run: reply with the prompt.
2. **Write the prompt to a file** at once, with the file-creation tool, at step 1's `prompt_file`; check nothing before or after the write. The prompt is never typed into a terminal. Leave the file in place: the new session reads it as it starts.

   **Closing this tab.** Continuing the current work, this tab has nothing left to do once the new session has its rows, so the new session closes it. Its prompt's Steps start with the step below, with step 1's `close` line in place of the placeholder exactly as printed. With a null `close`, leave the step out and say in step 6's reply that this tab stays open. With a task given, this session keeps its own work, so the step is left out.

   > 1. First, start the old tab's close, in one shell call: `<close line>`. It runs on its own, detached, so carry on with the next steps at once. It waits until the old session is gone, or idle with no turn for a minute, runs no background subagent, its last reply has been heard (nothing in its tab's waiting or pending folder in the voice's run folder), it owns no queue row outside Done and Canceled and its tab isn't the one in front, all holding for a minute in a row, then closes its tab with `supacode tab close --background`. Its last line, in the `-close.log` file the line names, says what happened: "closed tab" or "already closed" means the tab is gone; any other line leaves it open, for the user to close. When the user asks about the old tab, read that line and tell them. Never close that tab any other way.
3. **Open the tab** from the shell tool, with the name and the absolute path in place of the placeholders, and everything after `--input` in single quotes:

   `supacode tab new --worktree "$SUPACODE_WORKTREE_ID" --title '<name>' --background --input 'coo --no-ask-user -n "<name>" -i "Read <prompt file> and follow it as your first prompt."'`

   The first prompt only names the file, never holds its text: a process's command line is visible to every process on the Mac, and a pattern kill (`pkill -f`) matching any phrase in the prompt would end the new session.

   The new tab's own shell runs `coo`, the Copilot coordinator's alias, so this is not running `copilot` from your own shell. Always pass `--background`: the tab never takes focus, and the user switches to it when they are ready. This session stays open until the new one closes its tab (step 2, "Closing this tab"), or, with that step left out, until the user closes it. The command's exit status is the check: don't look for the new session afterwards. If it fails, reply with the prompt.
4. **Move the queue rows**, only when this session keeps the work queue (a coordinator) and either it is continuing the current work with a chosen name (step 1's `own`), or the given task has a queue row this conversation names by its ID. A given task with no named row moves nothing and reads no queue. Nothing moves, and the reply says so and why, when continuing with a null `own`, a null `home`, or a home with no `queue`. For a `--row` ID in `rows_closed` or `rows_absent`, say it wasn't moved. Otherwise step 1's `rows` are the fresh read of the rows to move: in each row's `text`, set the Owner cell to the new name, and edit `queue` with one `apply_patch` that replaces exactly those lines, then commit it in this turn as `ops-coordinator`'s "Committing in the home" says, with a subject such as "Queue: <IDs> to <new name>".
5. **Step back**, when continuing the current work: from then on this session takes on no new work, lands nothing and starts no queue row; a report that still reaches it, it asks the user to paste into the new tab. Each such turn holds off the close until it ends and its reply has been heard. A handoff of a given task leaves this session on the rest of its work.
6. **Reply** with one short line naming the new session and its tab, and saying the work moved when it did ("Work moved to handoff 3, in a new background tab, which closes this one once this reply has been heard and you've moved to another tab."), then whatever your own reply rules add, such as a coordinator's spoken block. Do not repeat the prompt.

When a condition above doesn't hold, the helper or `supacode tab new` fails, or the session is outside Supacode, your reply is the prompt alone, for the user to copy and paste into a new session, followed only by what your own reply rules require at the end, such as a coordinator's spoken block. It opens nothing, moves no row and has no close step.
