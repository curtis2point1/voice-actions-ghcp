---
name: ops-next-step
description: "Repeat the single next action item from this conversation in one or two short sentences. Use only when the user runs /ops-next-step or asks for it with a phrase such as \"just repeat the final action item\", \"repeat the next step\" or \"what was the next step again\". Not for a request to carry on with the work, such as \"keep going, what's next?\", a question about a new result, planning new work, a list of steps, or a status report."
---

# Next step

Say the one thing that happens next, and nothing else. The user asks when the last reply buried it, or when they are on voice and heard only part of it.

1. **Find the one item.** Take the item the latest reply gives as next: the one it labels next, otherwise its first open item, whether a step or a question. "Final" or "last" in the request means this item, not the last of several steps. If the latest reply names none, use the most recent earlier item this conversation does not show as done.
2. **Say it in one or two sentences.** Name who acts: "Next, run `/ops-spec refine notifications` to settle its eight open decisions, one at a time." Keep the exact command, file or name the user needs to act. Replace a label coined earlier (option 2, Q3, step 4) with what it stands for, and describe everything else in plain words.
3. **Stop there.** One item only: no later steps, preamble, recap, other things to do, or follow-up question, and do not start the work. If the item is a question, repeat it with its choices; do not answer it.

If this conversation names no open item, say so in one sentence.
