# Refine

Bring a spec to the point where a session with no prior context could carry it out, stopping only at steps marked `Needs approval`. This mode changes the spec only; it does not start the work.

1. Find the spec and check its status: `done` or `cancelled`, say so and stop. Otherwise read it in full, and check its claims against the repo with read-only lookups.
2. Look for what would stop an executing session or send it the wrong way:
   - open decisions
   - facts that are unverified or stale
   - steps that do not say what to change, where, or how to check the result
   - expected outcomes that cannot be run or observed
   - steps that need a reserved action and lack `Needs approval`
   - steps that build for a scenario nobody has confirmed, or that delay a working version
   - required sections that are missing
3. Fix what the evidence settles, and say what you changed. Ask the user the rest in your reply, a few questions at a time, the most consequential first, each with a recommendation.
4. Record each answer under `Decisions` with the date. Update `Start here` and `updated`, and add a line to the progress log.
5. Run the ready test below. If it passes, ask the user whether to mark the spec `ready`, and set `status: ready` only when they say yes. A spec that is already `in progress` keeps that status.
6. Commit the spec if commits are allowed.

## Ready test

The test is whether a session with no prior context could walk the key steps. The spec fails if any step would force a question, a guess, or a choice that is the user's to make. Stopping at a step marked `Needs approval` is expected and is not a failure.

This session cannot run that test itself, because it knows what the spec leaves out. Once step 2 finds nothing more, have the `ops-reviewer` agent run it, or the repo's own reviewer agent if it has one:

- Give it the spec's path and ask for the ready test. Tell it nothing about the conversation. Ask it to write its full findings to a file in your scratchpad and return only the verdict, at most ten lines of must-fix findings, and the file's path.
- Treat what it reports as findings to check, not as settled. Fix what the evidence supports and take the rest to the user.
- Tell it to report only what would make a fresh session build the wrong thing or make a check unsafe, and not what an implementer settles in passing, choices the spec leaves to the implementer on purpose, style, or the user's own decisions unless two contradict.
- Run it at most twice (user-level `ops-core.instructions.md`, "Testing and review"). The second round checks only the first round's fixes, plus anything that would build the wrong thing or make a check unsafe. After it, fix what it confirms, record anything left as "decide in use" or the implementer's choice, and treat the spec as passing.

Report what changed in the spec, the result of the ready test and what still blocks it, and the next command: `/ops-spec refine <name>` if questions remain, or `/ops-spec execute <name>` once the spec is `ready`.
