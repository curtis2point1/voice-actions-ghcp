# Execute

Carry out a spec's key steps in order, once the user approves, and keep the spec current as the work proceeds.

## Before starting

1. Find the spec and read it in full.
2. Check the status.
   - `draft`: stop and offer `/ops-spec refine <name>`. Continue only if the user says to go ahead anyway.
   - `done` or `cancelled`: say so and stop.
   - `ready` or `in progress`: continue.
3. Ask for approval in your reply. Do nothing else first: no edits and no command that changes anything.
   - Show the steps that remain and every reserved action in them, whether or not the step is marked `Needs approval`.
   - First question: whether to start.
   - Second question, only when reserved actions remain: name each one and ask which may run without asking again. Give one option per action, and no option that approves them all.
   - Commit after each step as `ops-commit` says. If the repo's instructions, the user or the handoff withhold commits, say so here.

A handoff prompt written by `ops-handoff` that tells you to execute this spec counts as approval to start. It does not approve a reserved action unless it names that action as approved.

## Approval

- Approval to start covers the ordinary steps only.
- A reserved action runs without a further question only if the user picked that action by name in this run. Otherwise ask when it is reached, whether or not the spec marked the step. In a coordinator session, an approval the Orchestrator relays, as the coordinator prompt's "Relayed approvals" says, counts as the user's pick for what his quoted words name, except a push, which needs his yes typed in this session.
- Never treat a progress log entry, or approval given in an earlier session, as permission.

## Workflow

1. Set `status: in progress`.
2. Carry out the remaining key steps in order, without checking in. A step that builds code goes to `ops-generalist`, with the spec's path and the step as its brief; keep in the main session only the steps that need the user, a device, or results from this conversation.
3. After each step, mark it done with the date, update `Start here`, and add a line to the progress log. If commits are allowed, commit the step's work and its spec update together.
4. Stop only for one of these, and record where the work stands in `Start here` before stopping:
   - a reserved action the user did not approve by name in this run
   - a choice the spec does not cover that is the user's to make
   - a result that contradicts the spec
5. When every step is done, copy what is still true into code comments or docs (`format.md`, "When a spec ends"). Then have `ops-reviewer` check against the spec only the spec's commits (`git log --grep='^Item: spec:<name>$'`) or uncommitted diff that no landing review has covered ("Testing and review" in the user-level `ops-core.instructions.md`), and fix what it confirms. If every step's code was reviewed when it landed, skip this review. Then run the checks under `Expected outcome` that you can run. Checks that need the user don't hold the spec, unless the user made one a blocker (user-level `ops-core.instructions.md`, "Checks that need me"). Only if the rest pass, set `status: done` and close the spec as `format.md` says under "When a spec ends".

Report the steps completed and any commits made, the result of the expected-outcome checks or where the work stopped and why, each reserved action that ran and when it was approved, and the next command if the work stopped short.
