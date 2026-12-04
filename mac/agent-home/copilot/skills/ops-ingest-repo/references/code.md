# Code and docs: the static review

For the plan's `review` and `removed` files, writing `## Knowledge`. Read each file at the plan's revision, `git -C <checkout> show --no-textconv --no-ext-diff '<revision>:<path>'` (a removed one at the start), each path single-quoted as the plan gives it, never the working tree, which may differ.

## Map first

Before explaining, map the boundary: what each folder and file is for, the entry points (scripts, commands, mains, hooks), the configuration and its defaults, the tests, the docs, and what calls, imports, reads or writes what. Mark each edge observed, conditional, inferred or unknown. Follow an edge only inside the boundary; one that leaves it stays unresolved, named as such. Unchanged files (`unchanged`) are read only to explain a changed file's effect on them.

## What to explain

By coherent subject (a component, a flow, an interface), not by file or by language, with every reviewed file accounted for:
- **Purpose and scope:** what it is for, stated goals and non-goals, who or what uses it. Stated intent (a README, a comment) is kept apart from what the code does.
- **Behavior:** the important functions, stages and commands, with their conditions, defaults, parameters, calculations, ordering, outputs, edge cases and failure paths. Explain the mechanism and its reason ("refuses a path with `..` before any read, so a handoff can't name a file outside the store"), never a slogan ("handles paths safely").
- **Interfaces and contracts:** inputs and outputs, file formats, fields and their types, units and keys, exit codes, what a consumer relies on.
- **Wiring:** how a launcher reaches an entry point and which variant runs when; what is unresolved stays unresolved rather than guessed from names or imports.
- **Design and rationale:** conventions, trade-offs and constraints the source states or shows. Inference is labeled.
- **Operation:** how it is invoked, its prerequisites, its external effects (files, network, processes), retries and cleanup, and absent controls.
- **Architecture:** how the parts cooperate, in prose; a Mermaid diagram only when it adds understanding, its edges labeled as above, marked `syntax-reviewed, not rendered`.

Each claim carries its evidence: `path:L20-L49` at the revision, and its class: **observed**, **stated intention**, **inferred**, **[conflict]** (two sources disagree: keep both) or **unresolved** (with what's missing). A file's name never says what it does.

## Coverage

End `## Knowledge` with a coverage table: each reviewed file, its purpose in a line, and the section that explains it, or the gap and why. Then the removed files, each with what it held, as a fact about the revision: a removal retracts nothing; `add` decides. A file with significant logic needs an explanation or an explicit gap; "supporting" never hides one.

## By kind of source

| Source | Read it for |
| --- | --- |
| Python | Module purpose, imports, entry points, signatures and defaults, control and data flow, state, external effects. Read it; `ast.parse` only with `python3 -I` from the run folder, the source piped in, never an import of the project. |
| Shell | Arguments and quoting, environment defaults, the ordered commands, exit-status checks, `set` flags, traps, temporary files, cleanup, filesystem and network effects. Never execute, source or expand it. |
| SQL | Dialect, statement order, sources and targets, joins and their cardinality, predicates and nulls, aggregations, keys and grain. Dynamic SQL stays unresolved. |
| Docs and config | Stated intent and settings, each as what it says, not what runs. |
| Tests | The behavior they assert, as intent; never "passes". |
| Notebooks | Code and Markdown cells by index, never outputs or metadata. |

## Keep out

Source dumps (summarize and cite instead), absolute paths outside the repo, credentials and private values, people's names unless the repo's own docs make them part of the subject, and anything outside the boundary.
