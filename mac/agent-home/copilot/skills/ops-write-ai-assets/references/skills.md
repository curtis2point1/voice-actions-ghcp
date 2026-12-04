## Skills

### Format and location
- Name new skills ops-<name>, in a matching lowercase-hyphenated folder containing SKILL.md.
- Repository skills go in .github/skills/. User skills go in skills/ under the Copilot config folder.
- SKILL.md needs name and description in its YAML frontmatter.
- Rename a skill only when I ask. Update its callers, and don't leave two active copies.
  Never rename skills you don't own, such as plugin skills.

### Description
The description decides when the skill gets picked.
- Say what task should trigger it, in words I'd actually use.
- Mention what it's not for when a similar skill exists.
- If it should run only when I invoke it, say so in the description and the body.

### Body
- Put invocation limits, required inputs, and the main steps first.
- For a skill with several actions, give each action its own reference file and say when to read it.
  Keep shared rules and approval stops in SKILL.md.
- Give each action a clear result and a stopping point. A preview, a proposed change, and a completed write are different results.
- Add a short example only when routing, permissions, or output shape would otherwise be unclear.

### Scripts and tools
- Add scripts or allowed-tools only when the skill needs them. Pre-approving shell tools skips my confirmation, so call it out.
- Don't copy frontmatter fields or flags from other platforms without checking that Copilot CLI supports them.
