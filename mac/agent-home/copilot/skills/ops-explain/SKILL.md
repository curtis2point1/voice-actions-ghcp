---
name: ops-explain
description: "Re-explain something already said in this conversation in short, plain, non-technical language. Use only when the user runs /ops-explain or asks for it with a phrase such as \"explain simply\", \"explain that again\", \"in plain language\", \"in simple terms\" or \"ELI5\". Not for a bare \"explain\", a question about one specific point, or a first explanation of code."
argument-hint: "[topic from this conversation; defaults to the latest response]"
---

# Explain

Re-explain something from this conversation so the user understands what it means for them. They ask when an earlier explanation, of work done, a finding or a decision they face, did not land. It failed for a reason: jargon, a buried conclusion, missing background, or too many details at once. Work out which, then build a new explanation from the user's side. Rewording the old one in shorter sentences repeats the failure.

Topic (blank means the latest response, or the decision that is waiting on the user): $ARGUMENTS

If the topic could mean more than one thing, explain the most likely one and name it in plain words in the first line, so a wrong guess is obvious.

## What the user should come away with

Lead with the first; include the rest as they apply.

1. **The bottom line.** One or two sentences: what this is and what it means for them.
2. **The picture.** The idea itself, made concrete enough to reason about.
3. **The consequences.** What changes, what it costs, what could go wrong, and what can be undone later.
4. **Their move.** What they need to decide or do, put as a plain question. If nothing is needed from them, say so.

For a decision, give each choice as an outcome ("if you pick this, then…"), then which one you would pick and what it gives up. For work already done, say what is different now, what is still not done, and whether anything needs their attention.

## Making it clear

- **Plain words.** Write for a smart person from outside the field. Replace a technical term with what it does. If they will need the exact name to recognize or act on something, give it once, after the plain description.
- **Self-contained.** Replace every pointer with the thing it points to: no "option 2", "item 6b" or labels coined earlier, and no file path or ID standing in for a description.
- **Concrete first.** Show what happens in their actual situation ("when you press this, that happens") before any general statement.
- **Analogy.** Use one from everyday life when the idea has a familiar counterpart. If the analogy breaks down somewhere that matters to the decision, say where.
- **Table.** Use one to compare choices, or before against after, across the same few plain-word attributes.
- **Illustration.** Use a small text diagram in a code block when the point is a flow, a sequence, or how parts relate. Keep it narrow enough for a terminal.

Usually one of the last three carries the explanation. Using all of them makes it longer without making it clearer, and a forced analogy is worse than none.

## Staying accurate

- Simpler must not become wrong. Keep any risk, cost or uncertainty that would change what the user decides, and cut the detail that would not.
- When the decision is whether to approve an action, describe it in plain words, then name exactly what would run. Approval covers only what is named, so the user has to see the name before answering.
- If re-explaining shows the earlier explanation was wrong, incomplete or overstated, say so plainly and give the corrected version.
- Work from what is already in the conversation. Look something up only when you would otherwise be guessing, and say what you do not know.
- Explaining is the whole task. Do not act on the decision or carry on with the work.

## Length

As short as it can be: typically a few short paragraphs, or a table and a few lines. When the gap was missing background, supply it even if this runs longer. Start with the bottom line, with no preamble. When a topic has many parts, cover the ones that affect the outcome and leave the rest out.

If the user asks again about the same topic, the last attempt missed too. Change the angle, with a different analogy or one concrete case walked through start to finish, instead of trimming the same explanation.
