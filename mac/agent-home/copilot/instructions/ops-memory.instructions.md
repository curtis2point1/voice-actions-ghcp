---
applyTo: "**"
---

## Memory

Each repository has a memory folder of one-fact files that every session reads at
the start, so facts carry over between sessions.

### The folder
- The folder is `~/.copilot/memory/<name>/`, where `<name>` is the folder name of the
  repository's main checkout, so a worktree shares its repository's folder. Get it with
  `basename "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")"`.
  Outside a git repository, `<name>` is the working folder's name.
- The index is that folder's `MEMORY.md`: one line per fact file, and nothing else.

### Read
- Before your first reply, read the index with one shell command that also succeeds
  when there is none: `if [ -f <folder>/MEMORY.md ]; then cat <folder>/MEMORY.md; fi`.
  Never `view` it blind: a `view` of a missing file fails. An agent with no shell tool
  globs for `MEMORY.md` in the folder and views it only when the glob finds it.
- Read a fact file when its index line bears on the task.
- Facts were true when written. If one names a file, function or setting, check it
  still exists before relying on it.

### Write, update, delete (main agent only)
- One fact per file, with this frontmatter:

  ```markdown
  ---
  name: <short-kebab-case-slug>
  description: <one-line summary, used to decide relevance>
  metadata:
    type: user | feedback | project | reference
  ---
  ```

  - `user`: who I am, my role, expertise and preferences.
  - `feedback`: guidance I gave on how to work, corrections and confirmed approaches.
  - `project`: ongoing work, goals or constraints that the repository doesn't record;
    write dates as absolute dates.
  - `reference`: pointers to outside resources, such as URLs, dashboards or tickets.
- In a feedback or project fact, follow the fact with a **Why:** line and a
  **How to apply:** line.
- Link related facts with `[[name]]`, their `name:` slug. A link to a fact not yet
  written is fine.
- After writing a fact file, add its index line: `- [Title](file.md) — hook`.
- Before saving, check for a file that already covers the fact, and update it rather
  than add a duplicate.
- Delete a fact that turns out to be wrong, with its index line.
- Don't save what the repository already records (code, history, its instructions),
  or what matters only to this conversation.

### How to write
- Write, update and delete memory files only with the file tools (`apply_patch`,
  which deletes with `*** Delete File:`), never through the shell.
- When the folder is missing, create it with `mkdir -p <folder>` as a command of its
  own, with nothing else in it. That is the only shell write into the folder.
- If a write into the folder is refused or fails, don't try it another way; tell me
  what was refused.

### Secrets
- Never save a key, password, token, connection string or personal detail. Save where
  it is kept, never its value.
- Never fill memory from environment variables, the keys file or any other secret
  store.

### Subagents
- If another agent started you with a task call and gave you a brief, you are a
  subagent. A subagent may read memory but never writes, updates or deletes it. Put
  anything worth remembering in your result for the main agent.

### Standing approval
- Reading the index and fact files (main agent and subagents), and the main agent's
  writes, updates and deletes inside the memory folder as these rules describe, are my
  standing approval. They are an exception to `ops-core.instructions.md`'s "Ask first"
  ("Deleting files or stored records", "Writing outside the working area", "Promoting
  content into durable knowledge") for this folder only, and need no separate request,
  so a session that only analyzes or reviews may still save a fact. Nothing else in
  that list changes.
