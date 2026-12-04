# Create

Draft a new spec from what is already known. This mode creates only.

1. Take the work from the conversation and from any file the user names. Look up names and facts in the repo.
2. Check the live specs for one that already covers this work, with the query in `format.md`. If one does, stop and offer to refine it. If a finished or cancelled spec covers it, say the work was finished or cancelled before, then carry on.
3. Name the file. Use the name given, or make a short lowercase-hyphenated one from the work. A name is taken by any file in `specs/` or `specs/archive/`, finished ones included: if a live spec holds it, stop and offer to refine that one; if a finished or cancelled one does, pick another name.
4. Write the spec with `status: draft`. Fill the required sections from what is known. Where a section cannot be filled yet, say what is missing in one line; do not pad it.
5. Do not interview the user. Put anything unknown or unverified under `Decisions` as open, for refine mode to settle. Ask only when there is too little to say what the work is.
6. Commit the spec if commits are allowed.

Report the file created, the open questions, and the next command: `/ops-spec refine <name>`.
