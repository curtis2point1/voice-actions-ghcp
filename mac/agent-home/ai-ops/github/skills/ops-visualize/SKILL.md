---
name: ops-visualize
description: On a request to visualize known content, add inline Mermaid to one selected or unambiguous current Markdown file, or return an explicitly requested copyable block. For native viewers such as Obsidian; not editable scene creation, architecture investigation, dataset plots, dashboards, UI mockups, rendering, or report embedding.
argument-hint: "[optional Markdown file] [content or section to diagram]"
---

# Visualize Markdown

Add a Mermaid diagram directly to an existing Markdown document for a viewer
that natively renders Mermaid. The document owns the diagram source; no
separate artifact or rendering tool is needed.

## Select The Target

Use this skill for a request to "visualize" or "diagram" content, or an explicit
`/ops-visualize` invocation. A word appearing in quoted content or ordinary
discussion is not an editing request.

1. Use the exact Markdown file specified in the request when provided.
2. Otherwise, use the one unambiguous Markdown file currently being discussed.
   Do not infer a target from the working directory, editor state, a recently
   modified file, or a directory search.
3. If no target is established or multiple files are plausible, ask which file
   to edit before reading candidates or writing. Do not create a new document
   or silently substitute a chat-only answer.

An explicit request for a copyable Mermaid block selects chat-only output and
needs no destination. A request to review or propose a diagram is read-only.
Creating a new Markdown file requires an explicit destination request.

For an ordinary eligible document, the diagram request authorizes the scoped
edit; do not add a routine approval gate. Private briefs and `people/` files
still need exact-file approval for this invocation. A prior mention, saved
pointer, or directory name is not that approval.

## Read And Diagram

Read the selected document and relevant surrounding context before editing.
Use only its content and the user's supplied facts. Do not follow links, search
private sources, or research architecture to fill gaps. If a missing fact would
change a branch or relationship, ask for it rather than inventing it.

Choose the diagram type without requiring the user to know Mermaid syntax:

| Meaning | Mermaid form |
| --- | --- |
| Process steps, decisions, or data movement | `flowchart TD` or `flowchart LR` |
| Requests, messages, or handoffs over time | `sequenceDiagram` |
| Lifecycle or status transitions | `stateDiagram-v2` |
| Types or interfaces | `classDiagram` |
| Entities and their relationships | `erDiagram` |

Keep one main idea per diagram. Use short, readable labels and only meaningful
groups. Make arrow meanings clear: sequence, dependency, data movement, and
association are not interchangeable. Preserve conditions, exceptions, dates,
and uncertainty that affect interpretation. Do not infer ownership, entity
cardinality, or causality from a list or an unlabeled association.

Use common Mermaid syntax, simple identifiers, and quoted labels where
punctuation could be ambiguous. Include a non-empty `accTitle` and `accDescr`.
Do not add URLs, click links, remote assets, HTML labels, custom CSS, or
source-level configuration overrides. Viewer Mermaid versions differ; do not
claim compatibility with every version.

## Edit And Finish

Insert a fenced `mermaid` block beside the relevant explanation, using the
requested section when specified. Add a short caption or adjacent explanation
when needed to make the diagram's purpose and qualifications understandable.

Preserve frontmatter, existing prose, facts, source references, section order,
and unrelated diagrams. Add rather than replace prose unless the user requests
replacement. When the request clearly revises an existing diagram, update that
block instead of adding a duplicate. Do not otherwise reorganize the document.

Use ordinary file tools only. Do not create `.mmd`, `.svg`, or image files,
invoke npm, Mermaid CLI, Graphviz, a browser, or any report renderer, install tools,
or use a remote renderer. Rendered images and embedding into HTML, DOCX, or
other output documents are outside this skill; explain that they require a
separately authorized Graphviz-capable workflow, not an automatic handoff.

Review the edited block for syntax, balanced delimiters, readable labels, and
agreement with the source, then inspect the scoped diff. Report the file and
section changed, or the copyable block for chat-only output. Report missing
inputs, denied access, or write failures explicitly. Without actual viewer
evidence, do not claim that the diagram was rendered or visually verified.

## Behavioral Examples

| Request and context | Expected behavior |
| --- | --- |
| "Visualize this flow" while discussing one eligible Markdown file | Read that file and add an inline Mermaid diagram beside the flow's explanation. |
| "Diagram the handoffs in projects/example/README.md" while discussing another file | Use the explicitly specified file, not the conversational default. |
| "Diagram this" with no established file or several possible files | Ask for one target; do not search candidates, create a file, or silently return a substitute. |
| "Give me a copyable Mermaid block for this flow" | Return the fenced block without editing files or rendering. |
| "Diagram the workflow in specs/repository-intake-integration.md" | Add an inline Mermaid diagram beside the workflow explanation, preserving the Spec's agreement and status. |
| "Embed a diagram image into a DOCX report" | Explain that report embedding is outside this skill and needs a separately authorized Graphviz-capable workflow. |
