## Instruction Files

Instruction files hold guidance that applies to everything in their scope. Put single-task workflows in a skill instead.

### Format
- .github/copilot-instructions.md, AGENTS.md, and CLAUDE.md apply to the whole repository. Follow the target's existing conventions.
- .github/instructions/NAME.instructions.md needs YAML frontmatter with applyTo. Pick a glob that matches only the intended files, and test it against a few real paths.

### How they combine
- All applicable instruction files load together, and no file automatically overrides another. Remove conflicts instead of claiming precedence.

### Links
- @relative-path references are expanded immediately in copilot-instructions.md, AGENTS.md, and CLAUDE.md, so the linked content always loads. They are not expanded in *.instructions.md.
- For optional detail, link to it and say when to read it.

### Check
- Confirm the scope, frontmatter, and links work in Copilot CLI. A file existing doesn't mean it's active.
