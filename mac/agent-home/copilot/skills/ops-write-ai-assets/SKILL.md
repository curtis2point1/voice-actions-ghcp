---
name: ops-write-ai-assets
description: Write or revise an instruction file, skill, or custom agent when I name the asset type and purpose. Not for choosing an asset type, installing, promoting, or rolling out assets.
---

## Write AI Assets

I choose the asset type and scope. When revising, read the existing asset first.
Writing an asset doesn't activate, install, or publish it.

Before drafting, read the reference for the asset type:
- [Instruction files](references/instruction-files.md)
- [Skills](references/skills.md)
- [Custom agents](references/agents.md)

### Write less
- Add a rule only when the model's default behavior doesn't match what I want. Don't restate what models already do well.
- Don't repeat rules from `ops-core.instructions.md` (approvals, commits, testing and review). Assets inherit them.
- Leave out history: retired features, old designs, and lists of things that aren't required.
- Say each rule once, where it's used.
- Keep detail in the asset that owns it. Link to it rather than copying it.

### Write plainly
- Write the asset in the voice you want back: short sentences and everyday words.
- Use direct verbs and clear conditions: what to do, when, and when to stop or ask.
- Keep a short safety or approval rule next to the action it limits.

### Two kinds of output
- **Output for me** follows the reply rules of the session that produces it. Don't add separate style rules unless the asset needs a specific format.
- **Output for another agent** (prompts, handoffs, assignments): say what it must contain, such as inputs, allowed sources and effects, the stopping point, and what to return. Let the model choose the wording and style.
- When an asset produces both, have it label each part, for example "Prompt for the new session:" and "Note for you:".

### Check the draft
- Confirm the format and every linked path are valid.
- Read it as the agent would. Is the next step and the stopping point clear?
- When testing is possible, try an in-scope request, an out-of-scope request, and a missing-input case. Check what the agent actually does, not just the wording.
- Tell me which important paths weren't tested.
