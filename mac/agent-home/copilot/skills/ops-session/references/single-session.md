# Single Session

Use for a single-session summary, `prompt`, or `recap`. For names only, load
[Name lookup](name-lookup.md), resolve the ID, then continue here. Do not read
that reference for an explicit ID, remembered selection, or default lookup.

## Select and Retrieve

- A fresh bare invocation selects the latest other session. Untargeted `prompt`
  and `recap` use the remembered ID, or default selection if none exists.
- Use the matching query below once. Remember the returned `session_id`.
- Query only the past seven days. If empty, report no eligible history in
  that window without widening or retrying against older history.
- Results are newest first; interpret them oldest first. If four turns do not
  resolve a reference, use the selected-ID query with both `LIMIT 4` clauses
  changed to `LIMIT 12`. Do not reselect or exceed 12 turns.
- If no substantive prompt is found within that coverage, say so. Do not
  summarize runtime boilerplate as a user request.

### Default Selection and Four Turns

```sql
WITH selected AS (
  SELECT s.id, s.summary, s.cwd,
         MAX(julianday(t.timestamp)) AS latest_activity_jd
  FROM sessions AS s
  JOIN turns AS t ON t.session_id = s.id
  WHERE s.id <> '<CURRENT_SESSION_ID>'
    AND julianday(t.timestamp) BETWEEN julianday('now', '-7 days')
                                   AND julianday('now')
  GROUP BY s.id, s.summary, s.cwd
  ORDER BY latest_activity_jd DESC, s.id ASC
  LIMIT 1
)
SELECT s.id AS session_id, s.summary, s.cwd,
       t.turn_index, t.user_message, t.assistant_response, t.timestamp
FROM selected AS s
JOIN turns AS t ON t.session_id = s.id
WHERE julianday(t.timestamp) BETWEEN julianday('now', '-7 days')
                                AND julianday('now')
ORDER BY julianday(t.timestamp) DESC, t.turn_index DESC
LIMIT 4
```

### Explicit or Selected ID and Four Turns

No rows means the ID was not found. A metadata row with null `turn_index`
means the session exists but has no indexed turns in the past seven days,
not an unanswered prompt. Do not retrieve older turns.

```sql
WITH recent_turns AS (
  SELECT turn_index, user_message, assistant_response, timestamp
  FROM turns
  WHERE session_id = '<SESSION_ID>'
    AND julianday(timestamp) BETWEEN julianday('now', '-7 days')
                                AND julianday('now')
  ORDER BY julianday(timestamp) DESC, turn_index DESC
  LIMIT 4
)
SELECT s.id AS session_id, s.summary, s.cwd,
       t.turn_index, t.user_message, t.assistant_response, t.timestamp
FROM sessions AS s
LEFT JOIN recent_turns AS t ON 1 = 1
WHERE s.id = '<SESSION_ID>'
ORDER BY julianday(t.timestamp) DESC, t.turn_index DESC
LIMIT 4
```

## Output

For a summary, use this template, normally 120-200 words total or less:

```markdown
# <Session name>
> <Date>, <time> <local timezone label>

### Prompt
<Latest substantive request in plain language.>

### Response
<Corresponding response explained in relation to the request, including any
material mismatch or missing answer.>

### Status
<What was answered, what remains unfinished, and any action or decision
requested of the user.>

---
```

The quoted line carries the retrieved exchange's date and time in the user's
local timezone. State when no user action is requested; do not invent next
steps. Keep the closing horizontal rule.

For `prompt`, return only the heading, the quoted date line, the `### Prompt`
section, and the closing rule. For `recap`, use the separately loaded recap
instructions instead of this summary format.
