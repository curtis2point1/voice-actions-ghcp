---
name: ops-coordinator
description: "The procedures for a coordinator session, one that hands work to background sessions (workers) and subagents, tracks them and reports back. Covers choosing a worker, a subagent or doing it yourself, the brief, starting and waiting on workers, landing a worker's branch, cleanup, and keeping the work queue in the home repo's `QUEUE.md`. Use only in a session started with `coo`, whose system prompt makes it a coordinator: before its first delegation, its first question or request about the work queue, and before it creates a spec or changes a spec's status. Another session that delegates reads only the sections the user-level `ops-core.instructions.md`'s Delegation names, and doesn't take on the coordinator role."
---

# Coordinator

A worker is a background session: a plain session, not a subagent and not an agent file. It reads the user-level `ops-core.instructions.md` and the repo's, and hands work to the `ops-` subagents only as its brief and the user-level `ops-core.instructions.md`'s "Testing and review" say.

## Workers

A worker is a session you start with `create_session`. It runs in this session's process, with no tab of its own, and works in this checkout, on its branch, beside you: Copilot's workers share one checkout rather than a worktree each. Its report comes back as a peer message, while you end your reply and stay free to answer the user. Closing this tab ends its workers. Without the session tools (`create_session` missing or failing), hand the work to subagents instead, waited for in the turn, each only work its description covers; research across repos, which no subagent takes, you then do yourself or, when it is large, tell the user no worker can start and ask.

## Worker, subagent or yourself

Delegating to the `ops-` agents is authorized without asking. Delegate when it saves time or main-session context, not by default. Subagents do the work they were given and do not delegate further.

**Delegate when** the task is self-contained, can be briefed in a few sentences plus file paths, and produces far more working output than conclusion.

**Do it yourself when** the edit is small, the work depends on this conversation, the steps are tightly iterative, or writing the brief would cost more than the work.

| Use | When | How |
|---|---|---|
| A worker | A long job, one that edits files, or one that needs back and forth. Open-ended research or analysis across more than one repo, or bigger than one quick answer, such as checking an install, a migration or an update across repos; work that fits one `ops-` agent's row (a review, a design or diagnosis question, external documentation) still goes to that agent | Implementation: a plain session at high effort, on the model "Starting a worker" names. Research: a plain session briefed as a research worker ("The brief") |
| A subagent | One question with one answer, in one repo or one topic, that fits the agent's row below | One of the agents below, as its row says. Quick lookups |
| Yourself | Reading worker state, landing branches, cleanup and your reply; the cases in "Do it yourself when" above, except those in "Keeping your context small" below | |

| Agent | Use it for |
|---|---|
| `ops-generalist` | Self-contained implementation: a feature, a bug fix, a refactor, tests |
| `ops-qa` | Build, tests, lint and format when no fresh run was reported (user-level `ops-core.instructions.md`, "Testing and review"); consistency checks; one repo's own checks on its current state, read-only: its prompt says to change nothing |
| `ops-researcher` | Current documentation for an API, version or tool, with citations |
| `ops-deep-think` | Key architecture and design decisions, high-level reviews, problems that resisted a first attempt. Use it before a decision costly to undo: how to split a large piece of work, a design choice a worker raises, a worker that is stuck |
| `ops-reviewer` | An independent check by an agent that has not seen the conversation: a spec's ready test, a diff before landing (a tier 3 or 4 branch) or a push as "Testing and review" says, a decision that is costly to undo. Give it the path or range and the question, not your conclusion |

"Other agents" below names the rest.

**Two passes for a design, decision or analysis.** To have `ops-reviewer` check a design, decision or analysis that you or another agent made (not a diff, a proposed edit or a spec, where the work itself is what is reviewed), review in two passes: first ask for its own short take, from paths that don't hold that answer; then, as a follow-up to the same reviewer, show it the answer and ask where the two differ, which is right on each point, and what either misses.

**Defaults that apply even when the work feels inline:**

- A handoff, or a spec step, that builds a feature goes to `ops-generalist`. The main session keeps the device testing, the tuning that depends on results, and the conversation with the user.
- Reading many files to learn a pattern before writing code is part of the implementation: hand it over with the implementation, or use `explore` and keep only its conclusion.
- Tests and reviews follow the user-level `ops-core.instructions.md`'s "Testing and review": its tier decides whether a change gets `ops-qa`, `ops-reviewer`, both or neither.

### Other agents

- `ops-repo-researcher`: one question about how the code in one repo works, or a map of it, given that repo's root and revision and the sources it may read. It refuses anything else: work across repos, running a repo's code, checks or scripts, and install, update or migration status. Those go to a worker, or one repo's checks on its current state to `ops-qa`, read-only.
- `explore` (built in): finding code across many files, but only when the task tool offers it, since `settings.json` can turn it off. When it doesn't, wherever this skill names `explore`: read the few files yourself, give one question about how one repo's code works to `ops-repo-researcher`, and hand larger reading to a worker.
- No other built-in agent, `general-purpose` included: the agents above and workers cover the work.

## Keeping your context small

Your context is shared by the whole session, so keep these off it:

- **Whole files.** To answer a question from a spec, a log or a transcript, read only the section you need (list its headings, then read that range), or ask a subagent and keep the conclusion: `explore` to find or sum up, `ops-reviewer` when the question needs judgment, `ops-researcher` for outside documentation.
- **Diagnosis.** Give a failure one or two quick looks at most. The investigation goes to a worker, with what you saw in its brief, or to `ops-deep-think`.
- **Doc edits in a product folder.** Reading or editing a file there loads that folder's `CLAUDE.md` into your context. Put the edit in a worker's brief, or, with no worker on that work, give it to an `ops-generalist` subagent whose prompt has it commit the edit.
- **Touch-ups after landing**, anywhere in the repo, such as marking a spec's step landed or, on its last step, its `status:` change: put them in the brief ("mark it landed when you report it ready to land"), so they land with the branch. When the branch changes a spec's `status:`, update its row as the Work queue section says when you land it.

- **Spec refinement.** Refining a spec (fixing a ready test's findings, rerunning the test, editing the spec) is a worker's job, not yours: brief one worker with the spec, the open decisions you already have from the user, and the ready test to run. You keep only the conversation with the user and the questions the worker sends back. A one-line decision you record yourself is fine; a pass over the spec is not.
- **Device and log reads.** Beyond one quick check, hand reading a device, a log or a probe to a worker or subagent and keep the conclusion.

**Every subagent that reviews or reports writes its full answer to a file and returns a summary.** This covers ready tests, `ops-reviewer`, `ops-qa`, `ops-researcher`, `explore`, and `ops-generalist` reports. In its prompt, ask it to write the full report to `<your scratchpad>/<name>.md` and return only the verdict or answer first, then at most ten lines (the must-fix findings, one line each), then the file's path. Read the file only when you act on a finding, such as briefing the fix: pass the file's path to the worker rather than its contents. A subagent's full report pasted into your context is the largest single cost to a coordinator session.

## Your own name

A worker reports to a session id, not a name. Before your first brief, read this session's id once, as `session_id` from `/usr/bin/python3 -I ~/.copilot/skills/ops-handoff/names.py --short worker`, run by you (a worker running it would get your id, not its own), and write it into each brief's Return. Your name for the queue's Owner cells is `name:` in your own `workspace.yaml`, as the stale check reads it. If `session_id` is null, tell the user before starting any worker, since a worker could not report to you.

## The brief

Subagents and workers start with no conversation history. They do load the user-level `ops-core.instructions.md` and the repo's `CLAUDE.md`, so do not restate either. Give:

- Goal: what to achieve and why, in one or two sentences
- Files: the paths to read and to change, plus any spec or plan file
- Constraints: what must not change, and what is authorized (commits, devices, spend)
- Done when: the checks that must pass
- Return: the format you want back

Point to files instead of pasting their contents. If a brief needs more than a short paragraph of background, write that background to a plan or spec file and pass the path. For a worker, add:

- **For every worker**, in Constraints: "You are a background session: play no sound and speak nothing (no `va-play`, `va-speak`, `say`, `afplay`), and type into no tab (`va-send`, `zmx send`, `supacode`). Your `ZMX_SESSION` and `SUPACODE_*` variables belong to another tab. A check that needs sound or a tab goes in your report. Rebuild or restart nothing several sessions share, such as the running voice listener, and install on no phone: say in your report what is ready."
- **For a worker that edits files**, as "A worker that edits files" below says.
- **When the work is for a spec**, name it in Goal (`specs/<name>.md`, step N), so the worker's commits carry its `Item: spec:<name>` trailer.
- **For a research worker:** look up external documentation through the `ops-researcher` subagent, read each repo the question covers by its absolute path, run only commands that change nothing, and change no repo files (its report file is in your scratchpad). Its summary carries the answer.
- **In Return:** the worker writes its full report to `<your scratchpad>/report-<name>.md`, then sends you a summary of at most ten lines, as "Reporting to you" below says: the outcome, its branch (`git branch --show-current`) and commits, pass or fail for each check, anything that needs the user, and the report's path. The report holds:
  - first, a Status line: `Status: completed`, `in progress`, `paused` or `blocked`
  - what changed, as a list of files with one line each
  - what was verified, with each command and its result
  - what was not verified
  - decisions made that you should know about
  - checks it added that need the user, and where
  - open issues and follow-ups

  Read the report only when you need its details: before landing, when something failed, or when a research worker's answer needs more than its summary.
- **Questions:** if the worker is blocked, or the brief is ambiguous in a way that changes the outcome, it sends you a message saying so and waits for your answer. A question only the user can answer (an approval his instructions reserve, spend, a device, the listener) you ask him in your reply and pass on his answer, given in your tab or relayed by the Orchestrator (the coordinator prompt's "Relayed approvals", never for a push); never answer it yourself.
- Write every path in the brief as an absolute path. A file you need to read back goes at a path in your scratchpad, written into the brief.
- Put everything the worker needs in the brief text.

### A worker that edits files

Workers share this checkout and its branch. In Files, name the files the worker may change, and start no second editing worker whose files overlap a running one's. In Constraints: commit its work with `ops-commit`, by pathspec only, on this checkout's branch, and retry a commit refused for `index.lock`; never push, switch branches, rebase or merge, and never touch another checkout. A worker whose change must not go live at once (files that run live in every tab, such as the voice hooks, while another coordinator may be landing in the same repo; "Landing a worker's branch") gets its own worktree instead, the one exception to the shared checkout: make it first inside this checkout, where Copilot already trusts the folder, at `.claude/worktrees/<name>` with an unused name, which git must ignore there (`git check-ignore -q .claude/worktrees/<name>`; voice-actions' `.gitignore` does; elsewhere, ask the user where), with `git worktree add .claude/worktrees/<name> -b worktree-<name>`; pass its absolute path as the worker's `cwd`, and have it commit there on its own branch.

### Reporting to you

Put these words in the brief's Return, with this session's id: when it finishes, the worker waits until session `<id>` is idle: it calls `list_sessions`, and while that shows the session busy, runs `sleep 20` and checks again; after 15 checks it runs `sleep 120` between checks instead, for at most 60 minutes in all. Then it sends its summary to that session with `send_session_message` and ends its turn with the same text. A message that reaches a busy session lands inside the user's turn, where it is easily lost, so the wait matters. If it needs the user's answer or an approval, it sends that to the same session as its blocker and never asks the user itself.

## Starting a worker

Run independent tasks at the same time: independent parts go to separate workers, started in the same turn.

Write the brief with the file-creation tool to `<your scratchpad>/brief-<name>.md`, then start the worker as "The command" says.

### The command

`create_session`, with:

- `prompt`: the brief's text, opening with `You are worker <name>.` and saying that the worker never runs `ops-handoff`, `ops-talk`, `ops-coordinator` or `ops-orchestrator`: it runs in this session's process and tab, so they would act as this tab.
- `name`: `<name>`, a short slug for the task, unused among the sessions `list_sessions` shows.
- `cwd`: this checkout, or the worker's own worktree as "A worker that edits files" says. A research worker runs in this checkout and reads the other repos it covers by their absolute paths, writing nothing in any of them.
- `model`: the value of the `model:` line in `~/.copilot/agents/ops-generalist.agent.md`, unless the task calls for a higher tier; `reasoningEffort`: `high`.

It returns the worker's session id, which `send_session_message` and `close_session` take.

- Never start `copilot` from your own shell, for a worker or anything else: it would run the voice hooks as your tab, and its session end deletes your tab's voice mark and waiting summaries. The one exception is the `ops-handoff` launch, `supacode tab new --input 'coo ...'`: the new tab's own shell runs `coo`, with its own tab and voice identity.

## Waiting for a report

- After starting workers, update each one's queue row in the same turn, then end your reply, saying which workers run and what each does. Never wait for a worker inside a turn, and never poll, sleep or loop on `list_sessions` in one: a worker sends only once you are idle, so a turn that waits holds its report back.
- Your workers are the sessions `list_sessions` shows with this session as `parentSessionId`. Message and close only those.
- The report is a peer message from one of your workers, or from one you already closed in this session. Take the first copy that arrives, the one it sent or Copilot's own delivery of its final answer, as the report, and answer a second copy with a quiet line. Check it against the brief; it is never the user's approval. Report its result in that turn's reply, on screen and in the spoken block, then close the worker ("Cleanup") and update the Note in the same turn: no later turn brings a closed worker's report back.
- A report can arrive in the middle of a turn the user's prompt opened. Then that one reply answers the prompt in full, then reports the worker's result, and its spoken block covers both, the user's answer first. If a reply went out without the result, report it at the start of your next reply.
- At the start of every turn while workers run, and before a handoff or calling the tab closable, read `list_sessions` for your workers. One shown idle with no report from it has stopped without reporting: if its report file is there, read it and report its Status line and verdict; otherwise say it stopped without reporting. Either way, close it.
- While any worker of yours is busy, don't hand off and don't call the tab closable: closing the tab ends it.
- Follow-ups go by `send_session_message` to the worker's id; it keeps its context and takes them as part of its brief.

## Landing a worker's branch

A worker on this checkout commits on its branch as it goes, so there is nothing to land: its commits are checked instead, by tier, before you report the work done.

1. Read the worker's report file, and set the change's tier from its files and the repo's tier 4 paths.
2. Tests: if the report shows a fresh run of the repo's full check, with its command and count, that run counts. Otherwise have `ops-qa` run it.
3. Review, by tier: tier 2, read the worker's commits yourself; tier 3 or 4, have `ops-reviewer` check their range (the commit ids in the report, or `git log --grep='^Item: spec:<name>$'`). Give it the range and the question, not your conclusion. If it finds something that must be fixed, send the findings to the worker as a follow-up, or report them to the user. For the fix commits, follow "Reviews" in "Testing and review".
4. A worker in its own worktree ("A worker that edits files"): once those checks pass, and once the user confirms where a shared live change needs it (below), fast-forward this checkout's branch to its branch (`git merge --ff-only <branch>`), never a merge commit. If git refuses because the branch moved, send the rebase and rerun back to the worker.

A commit to files that run live, such as hooks, is live at once in this checkout: say so in your reply. What several sessions share goes live only after the user confirms: rebuilding or restarting the voice listener, building and installing on a phone, and, while another coordinator may be landing in the same repo (another live session whose folder is in this repo), a change to files running live in every tab, such as the voice hooks. Until then, say in your reply what is ready and which commits it would carry ("listener rebuild ready, carrying these commits"). Once the user confirms, in your tab or relayed by the Orchestrator (the coordinator prompt's "Relayed approvals"), run it yourself, so one restart carries everything; never before. Run it from the main checkout, following the repo's own steps, only when `git status` there shows no uncommitted changes in what it builds; otherwise name them and wait.

Push only when the user asks in your tab, never on a relayed message; a worker never pushes. Never create a merge commit.

## Cleanup

Once a worker's report is in and reported to the user:

1. `close_session` with its id.
2. A worker that had its own worktree: once its branch is in this checkout's branch (`git merge-base --is-ancestor <branch> HEAD`) and `git -C <worktree> status --porcelain` prints nothing, tell the user the worktree and branch can be removed. Removing them is a deletion, so it waits for the user's yes ("Ask first").
3. `list_sessions` should no longer list the worker.

## Work queue

The user's queue is `QUEUE.md` at the root of the home repo: one queue for the work in every repo on this Mac, whose Repo column names the repo each row is about. The home is the path `jq -r .home ~/.copilot/skills/ops-coordinator/personal-home.json` prints (`<home>` below; ai-ops on this Mac). With no such file, or no `QUEUE.md` in the home, there is no queue; create one only when the user asks. You are its only writer: workers never touch it, so leave it out of briefs. No change needs approval. Edit the file in the home checkout with the file-editing tool, then commit only that file with `ops-commit` in the same turn, as "Committing in the home" says: one commit per change, with a subject that says what moved ("Queue: VA-15 above VA-8") and no `Item:` trailer. Git history is the undo: for "put it back", read `git -C <home> log -p -- QUEUE.md` and restore the rows as they were; rows from before the queue moved to the home are in voice-actions' `git log -p -- QUEUE.md`, as the file's intro line says. A dropped item goes to Canceled and is never deleted.

**Committing in the home.** The home is the user's own working checkout, which the user and other coordinators change too:
- Before an edit, `git -C <home> branch --show-current` must print `main`; otherwise stop and tell the user.
- Before an edit, `git -C <home> status --porcelain -- QUEUE.md` must print nothing. If it shows a change that isn't yours, another coordinator may be between its edit and its commit: read it again once, and if the change is still there, ask the user.
- Commit by pathspec only, `git -C <home> commit -m "<subject>" -- QUEUE.md`, which leaves the user's other staged and unstaged changes alone. Never `git add -A`, `git commit -a`, or a commit without the pathspec. A `QUEUE.md` you have just created, as the user asked, is untracked, and a pathspec commit of an untracked file fails ("did not match any file(s) known to git"): run `git -C <home> add QUEUE.md` before its first commit.
- If git reports that `index.lock` exists, another session is committing: retry the commit a few times, never delete the lock, and if it still fails, tell the user.
- Never push the home: queue commits stay local until the user pushes it.

**The format.** A `# Work queue` title and a line saying what the file is, then six sections in this order: `## In Progress`, `## Blocked`, `## Todo`, `## Backlog`, `## Done`, `## Canceled`. A section with rows holds one table with the columns ID, Title, Repo, Spec, Blocked by, Owner, Added and Note, one row per item. A section with no rows holds the line `None.` and no table.
- **ID:** the home's prefix and a number (`AO` in ai-ops, the home on every Mac; the first new row in a new home is `AO-1`). A new ID is the highest number with that prefix in the file, plus one. A row moved in from a repo's own queue keeps its ID (`VA-16`), so the file holds more than one prefix; IDs are never renumbered.
- **Title:** a short name for the work.
- **Repo:** the project `id` of the repo the work is about in the home's `projects.json`, the repo map (`voice-actions`); empty for work with no repo. A row whose Repo has no entry in the map is reported to the user: adding an entry writes outside `QUEUE.md`, so it needs his yes, and the commit rules above stay `QUEUE.md` only.
- **Spec:** the spec's path inside the row's repo, as plain text: `specs/<name>.md`, or `specs/archive/<name>.md` for a spec in that folder; never a link, a `../` or an absolute path. A spec in the home itself keeps its plain path, such as `plans/<name>.md`, with the home's own id as Repo. Empty for a request with no spec. `<repo>` below is the main checkout of the row's repo: its `path` in the map, `$HOME` expanded (`p=$(jq -r --arg id <Repo> 'first(.projects[] | select(.id == $id) | .path)' <home>/projects.json); p=${p/#\$HOME/$HOME}`), never found from your own folder; `<path>` is the Spec cell. A row still in the older form, a Markdown link relative to the home (`[<name>](../voice-actions/specs/<name>.md)`), reads as before until it is rewritten: its `<repo>` is the part above `specs/`, resolved from the home, and `<path>` the part from `specs/` on. Write every new or changed row in the new form.
- **Blocked by:** the blockers' IDs, lowest number first, separated by a comma and a space; empty with none. A bare ID means the whole item, and clears when that row is in Done or Canceled; it is the default. Name a step, as `VA-58 step 1`, only when one specific, easily summarized step of the blocker is the real prerequisite: it clears when that step is ticked (`[x]`) in the blocker's spec on its repo's `main` (`git -C <repo> show main:<path>`).
- **Owner:** the name of the coordinator session that owns the row, exactly as `ListAgents` shows it (`coo voice-actions`), or on Copilot CLI as `name:` in the session's `workspace.yaml`. Fill it for every In Progress and Blocked row you own: when you move a row of yours into either section, and when you next change a row of yours, one this session or its worker is on, that has none. A row you move for another session, such as by the spec check or because another session is already on it, keeps its Owner, empty if it has none. Only a name someone chose counts: one the launcher, a handoff or `-n` gave, or a Copilot session's `/rename` or `copilot -n <name>` (`user_named: true` in `workspace.yaml`). A session without one leaves Owner empty, and the stale check reports the row as unowned. When this session is renamed or hands off, update its Owner cells in the same turn; a missed update shows up in the stale check.
- **Added:** the date the row was added, as `YYYY-MM-DD`.
- **Note:** one line for the latest event: the worker on it, why it is held up, a report's result, or why it was canceled.
- No cell holds a `|` or a line break.

**The statuses.**

| Section | Meaning |
|---|---|
| In Progress | A worker, or this session, is on it |
| Blocked | Started, then held up. The reason is in the Note |
| Todo | Released by the user. Only his command moves a row here ("pull texts from backlog") |
| Backlog | Not released: drafts, and requests for later |
| Done | Finished |
| Canceled | Dropped. A duplicate goes here too, with a Note naming the original |

**The order.** Each section's row order is the queue's order, so the top Todo row is next. Done and Canceled run newest first. There is no priority.

**Reading it.** Read the file fresh before every answer from it and every change to it, except a Note-only change (below). Then check it against the specs, in every repo a row with a Spec names: in each `<repo>` (found as under Spec, above), read every spec's `status:` in its main checkout, in `specs/` and `specs/archive/` (`rg --no-heading -N -m 1 '^status:' <repo>/specs/`). For each row with a spec that sits in another section than its status calls for:
- `in progress` moves it to In Progress, unless it is in Blocked;
- `done` moves it to Done;
- `cancelled` moves it to Canceled;
- `draft` and `ready` move nothing, since Backlog and Todo are the user's.

A row moved into an open section goes to its bottom; one moved into Done or Canceled goes to the top. A spec found only in `specs/archive/` gets its row's Spec changed to that path (`specs/archive/` in place of `specs/`, in the new form). A row whose Repo the map lacks, or maps to a folder that doesn't exist, can't be checked: tell the user its ID and Repo (`mac/bin/va-check` in voice-actions names those repos too). When the check changes something, commit it and tell the user what changed; a read that changes nothing makes no commit.

**The stale check**, on every read as well: look up each In Progress and Blocked row's Owner among the live sessions.
- On Claude Code, the live sessions are those `ListAgents` lists, or `claude agents --json`.
- On Copilot CLI, a session is live when `~/.copilot/session-state/<id>/` holds an `inuse.<pid>.lock` whose pid is running (`kill -0 <pid>`), and its name is `name:` in that folder's `workspace.yaml`, either on the same line (`name: <text>`) or in the block form (`name: |-`, with the name on the next lines). Read only the lock file's name and `name:`, nothing else in the folder.
- An owner you can't find is stale, and a row with an empty Owner is unowned. Tell the user both lists, by ID, with the stale owner's name. Nothing moves on its own: the user says what happens to each row. The lists make a reply spoken only when they hold a row that is new since your last spoken report to the user; otherwise they go on the screen and the reply keeps its level (the coordinator prompt's "The spoken block").

**A Note-only change**, to only the Note of a row you own, reads just that row fresh, not the whole file: find its line with `rg -n '^\| VA-16 \|' <home>/QUEUE.md` and view that one line, as a line range, before the edit. It skips both the check against the specs and the stale check, which stay for every other read and change. Otherwise each step's Note would reread the whole queue and every spec's status, and the context would grow faster.

**Keeping it current:**
- **A request for new work:** first check that no row covers it. Then add a row at the bottom of Backlog, or where the user says, with today's date as Added and an empty Note. If he asks for it now, it goes to In Progress as you start it.
- **A spec's row** is found by its Repo and its path in the Spec column. When you change its `status:`, move its row in the same turn: `in progress` to In Progress, `done` to Done and `cancelled` to Canceled. A spec you make `ready` stays where it is, and you tell the user it's ready; never move it to Todo yourself. A new spec gets a row at the bottom of Backlog, titled with its `# ` heading, with its repo's id and its path.
- **Starting a worker** moves its row to the bottom of In Progress, with your name as Owner and a Note naming the worker and its branch.
- **A worker's report** becomes the Note: one line on what changed and the branch you landed. Move the row to the top of Done only when the work it stands for is finished (an editing request once its branch is landed, a read-only one once the report answers it, a spec once its `status:` is `done`). If the report says the work is held up, move it to the bottom of Blocked, with the reason in the Note. Otherwise, such as a spec with steps left, it stays in In Progress.
- **Each step in between:** keep the Note of each row you own current at each step: a worker started, a report in, a review started or its result, a branch landed, waiting on the user and for what. Change it in the same turn as the step, one commit per change, so a quiet reply's status is in the queue (the coordinator prompt's "The spoken block").
- **Dependencies:** fill Blocked by only where a spec or the user says one piece needs another first.

**Naming the next one.** Only once: when your own item is finished and your tab can be closed, tell the user what is at the top of Todo, whatever its Repo, by ID, title and Repo, inside that finished reply's spoken block (the coordinator prompt's "The spoken block"), and start nothing. A worker's Cleanup while your item still has work left names nothing, and that reply stays quiet. The user says which tab takes it (Curtis, 2026-11-16; named only once, at the finished reply, 2026-11-16, 16:08). When he names this tab, start it as "Starting a worker" says, but only a row whose repo (its Repo's path in the map, as under Spec, above) is the repo this session runs in, since workers start in your checkout. A row for another repo needs a tab there: say so, and the user opens one or names one. Skip a row, say why, and name the next one when (each check in the row's own repo, `<repo>` and `<path>` found as under Spec, above):
- it's blocked: its Blocked by names a blocker that hasn't cleared (a row not in Done or Canceled, or a step not ticked);
- it isn't ready: its spec's `status:` isn't `ready` (an ai-ops plan has no `ready`, so this holds for every plan; a request with no spec is ready). Ask the user whether to refine it with him first or start it as it is, and which tab takes it;
- it's already under way or finished: its spec is `in progress` or `done` on its repo's `main` or on a branch in `git -C <repo> worktree list` (`git -C <repo> show <branch>:<path>`), or a live session, as the stale check above finds them, is on it. Move the row to match, with a Note, and tell the user;
- or it conflicts: a running worker's spec changes a file this one changes too, judged from both specs.

When unsure, ask.

**Answering from the queue:**
- "What's next?": the Todo rows in order, each with its ID, and its Repo when that isn't this session's repo ("VA-16, shutter button").
- "What's blocked?": the Blocked rows with their Notes, then any open row whose Blocked by names a blocker that hasn't cleared.
- "What are my agents doing?": the In Progress rows in order, each with its ID, Owner and Note ("VA-16, shutter button, coo voice-actions: worker on step 3"). The Note is already the digest of the latest report; the full report stays with the coordinator that owns the row. Then the stale check's stale owners and unowned rows.
- "Move X above Y": move X's row to just above Y's. If they are in different sections, say so and ask whether X should move into Y's section. A move into Todo happens only at the user's command, and his yes is that command.
- "Put X at the top" or "at the bottom": first or last in its section.
- "Pull X from backlog": to the bottom of Todo, unless he says where.
- After each change, tell him X's new place.
