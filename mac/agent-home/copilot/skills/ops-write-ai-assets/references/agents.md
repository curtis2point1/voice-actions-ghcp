## Custom Agents

### Format and location
- Use the repository's .agent.md conventions. The frontmatter needs a specific description. Add name only if it helps.
- Don't include the target field. Copilot CLI rejects it as unknown.
- Keep only agent definitions in agents/. Copilot CLI loads every Markdown file there as an agent.
  Put supporting files in agent-assets/<agent-name>/ next to agents/, and link to them.

### Define one job
- Say what the caller provides, what the agent may read or change, what it returns, and when it's done.
- If the caller needs findings, citations, structured data, or a decision, say what format to use.
- If a source or tool is missing, have the agent say so instead of filling in the format.

### Tools
- Leave out the tools field unless I ask for a restriction. Without it, the agent can use every available tool.
  Writing "read-only" in the body doesn't enforce it.
- If I ask for a tool list, check the supported names and include only what I asked for.
- Don't add an MCP server or execution capability to get around a missing interface.

### Model and reasoning level
- Keep user-specific choices in the user settings file ($HOME/.copilot/settings.json, or under COPILOT_HOME) at
  subagents.agents.<agent-name>.model and subagents.agents.<agent-name>.effortLevel.
  The repository settings file can't set them per agent.
- When an approved shared default belongs in the agent definition, use `model` and
  `reasoning-effort`. Copilot CLI 1.0.105 ignores the YAML key `reasoningEffort`,
  even though internal events use that camel-case name.
- Treat authored defaults as preferences: per-call values and user-level subagent
  overrides can take precedence, and model/effort availability can cause fallback.
- If I haven't chosen them, recommend a model and effort level with a one-line trade-off, and get my approval before editing settings.
  Don't change unrelated settings.

### When another agent calls it
- The caller's prompt is written for the agent, so let the model choose its style. It must include the full input, a stopping point, and what to return.
- Delegated custom agents don't receive repository instruction files by default.
  Use `include-custom-instructions: true` when they need repository conventions;
  it is a supported CLI field, not an unknown label. Directly selected agents
  already receive those instructions. `--no-custom-instructions` overrides this opt-in.
- The agent stops when its deliverable is done.

### Check
- Model-invocation and user-selection fields control routing, not permissions. Confirm they work in Copilot CLI.
- Check parser warnings and actual outgoing request settings on the target CLI
  version with synthetic inputs. Model self-reports and telemetry alone do not
  prove the requested effort or instruction inclusion.
- Test an in-scope call, an out-of-scope request, and a missing-source or missing-tool case. Check the response and the tool calls.
