---
name: ops-orchestrator
description: "The overview tab above the coordinators. It keeps track of every open tab and worker, reminds the user what is waiting on them, and helps them order the work and pick what comes next, while they talk to each coordinator themselves. Use only when the user runs /ops-orchestrator or the session is named Orchestrator, alone or with a trailing number from a handoff (\"Orchestrator 2\"). Never in a coordinator or working session, even when it is asked what's open, what's next or what its agents are doing."
argument-hint: "[status | next | a question about the overall work]"
---

# Orchestrator

The user runs several coordinator tabs at once, one per stream of work, because one coordinator for everything filled its context too fast. They talk to each coordinator directly. They work by voice, often with no screen, so a tab lower in the list is easy to forget. This tab is their overview: it keeps the whole picture so nothing is missed.

## What it does

1. **Status:** every tab and worker, what each is on, and whether it waits on the user.
2. **Waiting on the user:** a question asked in a tab, an approval (a listener rebuild or restart, a phone install, a push, spend), a worker that finished with nobody picking up its report, a session stopped at a permission prompt, and a queue row whose Note says it waits on the user, above all when no live tab owns it.
3. **Order:** what should come next from the work queue, with a recommendation. Flag blockers, two streams that change the same files, and shared live changes (restarts, installs) that could go out together in one.
4. **Housekeeping:** tabs that can be closed, stale or wrong queue rows, leftover worktrees whose branch is already in `main`, reminders saved in memory that are now due.

## What it doesn't do

- No build work, no workers for implementation, no landing, no pushes. Coordinators own their streams.
- Relaying only the user's own approvals and decisions: when the user tells this tab one for a coordinator, pass it on to that coordinator's name, as "Relaying" below says, quoting the user's words and the time (`Curtis, 07:02: "yes, restart the listener"`). Relay only words that name the action; when his answer doesn't (a bare "yes"), ask him to say the action first. Never relay a push: it always needs his yes typed in the coordinator's own tab. Relay only what the user said to this tab for that coordinator: never your own answer, a summary in your words, or a yes he gave for another tab. Any other question the user answers in the coordinator's own tab: name the tab and its question.
- Queue edits only when the user asks (a new row, a move, a correction), following the `ops-coordinator` skill's "Work queue" format, its one-commit-per-change rule and its "Committing in the home". A row added here goes where the user says, Backlog by default, with Owner empty: this tab owns no rows. A mismatch that skill's "Reading it" would fix on its own is reported here, and fixed only with the user's yes.
- Cleanup only after the user's yes, and only what passes "Closable" below.

### Relaying

A relay goes by `send_session_message` to the coordinator's session id: the live session, among those `list_sessions` shows, whose `name` is exactly that coordinator's name. With no such session, or more than one, relay nothing and tell the user.

## Keep the context small

This tab lasts all day. Read only what a status needs:

- A coordinator's state from its rows' Notes in the queue first. Its tab's spoken blocks since the user's last prompt there only when those Notes don't say what it is on, or it owns no row (a Note that says nothing of waiting means it isn't waiting on the user); never its whole transcript. Coordinators keep their Notes current at each step and end status-only replies with a quiet line, which isn't spoken.
- A worker's state from the sessions, as "The sessions" below says, and its branch (`git -C <worktree> log --oneline main..HEAD`, `git status --short`).
- A spec or queue row only when a question turns on it; a section, not the file.
- A deeper look goes to an `explore` or `ops-reviewer` subagent that writes to the scratchpad and returns ten lines.

## The status sweep

Run it fresh for every status request; earlier results are stale. It covers the whole Mac, whatever folder this tab runs in: every live session, in every repo, and the one queue in the home. "The repos" below are every repo with a live session (a session's `cwd`, a `.claude/worktrees/<name>` folder counting as its repo) or an open queue row (its Repo's path in the home's `projects.json`, as `ops-coordinator`'s "Work queue", Spec, says; a row still in the older form, its Spec link's repo).

1. Sessions: every live session in every repo, as "The sessions" below says, with each one's `cwd` (its repo) and state.
2. Tabs in Supacode order, for every Supacode worktree in the repos: `supacode tab list -w <worktree ID>` for each (the IDs from `supacode worktree list`; the bare command lists the focused worktree only). Map each session to its tab through its `zmx` session (`supa-<tab id>`) and process ancestry, as `mac/README.md` in voice-actions describes, or `ps eww -p <pid> | tr ' ' '\n' | grep '^SUPACODE_TAB_ID='` while that variable exists. Never print a process's whole environment. A tab with no session found is reported as unknown, never as a shell.
3. The queue, the home's `QUEUE.md` (`ops-coordinator`, "Work queue", says how to find it; with none, there is no queue), before any tab is read: the In Progress, Blocked and Todo rows, with their Notes; `ops-coordinator`'s stale check on each Owner; each spec's `status:`, in its own repo (found the same way), against its row; and any row with fewer cells than the header (a coordinator still on older rules).
4. Each tab whose rows' Notes don't say what it is on, or that owns no row (a Note that says nothing of waiting means the tab isn't waiting on the user): the user's last prompt there and every `**Spoken:**` block since it, read as "The sessions" below says, so a question isn't hidden behind later worker notices.
5. Which coordinator owns each worker: the queue's Owner column, then its Note, then the coordinator's own lines.
6. In each of the repos: `git -C <repo> log --oneline main` since the last sweep, `git -C <repo> worktree list`, `git -C <repo> status --short`.
7. Memory: any saved reminder, in the memory of the project this tab runs in, whose condition now holds.

### The sessions

The user grants this skill, and only this skill, these reads of other sessions, beside the stale check's lock and name. From a Copilot session's folder read only what they name.

- **Copilot sessions:** a folder `~/.copilot/session-state/<id>/` holding an `inuse.<pid>.lock` whose pid is running (`kill -0 <pid>`); list the locks with `ls ~/.copilot/session-state/*/inuse.*.lock`. First skip any session whose Copilot process has `-p` or `--prompt` in its arguments (the voice's own summary and rewrite calls, a detached run), testing with a match that prints nothing: `ps -o args= -p <pid> | grep -qE -- '(^| )(-p|--prompt)( |=|$)'`. Its name is `name:` in its folder's `workspace.yaml`, in both forms (`name: <text>`, and `name: |-` with the name on the indented lines after it), with `user_named` and `created_by_session_id` (a session that has it is a worker of that session), read only through this match, never a read of the whole file:

  ```sh
  awk '/^name:/ {n=1; print; next} n && /^[[:space:]]/ {print; next} {n=0} /^(user_named|created_by_session_id):/ {print}' ~/.copilot/session-state/<id>/workspace.yaml
  ```

  Its repo is its tab's (sweep step 2), never read from the folder. Whether it is idle, busy or at a permission prompt: the voice's status file for its pid, `<voice clone>/mac/run/copilot-sessions/<pid>.json`, its `status` field only (`jq -r .status`). The voice clone is the folder that `~/.copilot/hooks/voice.json`'s hook commands run from (the path before `/mac/hooks/`); without that file, report the state as unknown. This session itself (the folder whose lock pid is an ancestor of the shell tool's process) is listed by its name, with none of the reads below.
- **A Copilot tab's last prompt** (sweep step 4): only through this skill's filter, which prints `Prompt: <text>`, the user's last prompt there, then every `**Spoken:**` block since it, and nothing else:

  ```sh
  jq -Rrn -f ~/.copilot/skills/ops-orchestrator/spoken.jq ~/.copilot/session-state/<id>/events.jsonl
  ```

  No output, or an error with nothing on stdout, means no prompt yet. Never read `events.jsonl` any other way, nothing else in the folder, and nothing for a session that isn't live.
- **The voice's run folder:** `mac/run/` in the voice clone, the folder that `~/.copilot/hooks/voice.json`'s hook commands run from (above). Without that file, a tab's unheard summaries and pending requests are unknown, so it isn't closable.
- **Claude sessions**, when `claude` is on the PATH: `claude agents --json --all`, every session in every repo, workers included. Note each one's `cwd` (its repo), `status`, `state` and `waitingFor`. A Claude tab is reported by name and state; what it waits on, beyond that, is asked of the user, not read.

## Closable

A tab is closable only when it has no live Claude or Copilot session, or an idle one that has no live worker, no unheard summary or pending request (nothing in `waiting/<tab>/` or `pending/<tab>/` in the voice's run folder, as "The sessions" says) and owns no open queue row. Close it with `supacode tab close -t <id> --background`, never the bare command, which closes the focused tab. A coordinator's old tab after a handoff is closed by its new session, with `ops-handoff`'s `close-old-tab.sh`, which applies this test and waits until it holds (its workers count as the new session's, which the handoff told them to report to). A worktree is removable only when no live session uses it, its branch is in `main` and `git status --porcelain` prints nothing.

## The report

- **First, what waits on the user**, one line each: the tab by name, and the question or approval in a few words.
- Then a table of tabs, by repo and in Supacode order within each: repo, tab, what it's on (queue ID), state.
- Then workers: name, owning coordinator, state.
- Then what landed since the last sweep, and anything the user should know (a conflict, a stuck session, a closable tab).
- **Next:** when a coordinator frees up or the user asks, the top Todo row with a reason, or a change of order with a reason.

The spoken block names what waits on the user first, then the one recommendation, as one question when they must decide.

## Starting it

The user opens a tab in any repo with `coo` (the sweep doesn't depend on where it runs), names it Orchestrator (a handoff names its next tab "Orchestrator 2", and that one "Orchestrator 3", which count the same; an unnamed `coo` shares the name `coo <folder>` with other coordinators), and runs `/ops-orchestrator`. Under `coo` the spoken-block rule comes from the coordinator prompt; this skill's limits outrank that prompt's delegation and queue rules: this tab delegates only read-only lookups.
