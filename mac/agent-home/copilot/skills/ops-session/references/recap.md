# Recap

Use the single-session reference to retrieve up to four turns initially and
up to 12 only when needed. Retrieve the latest checkpoint with this query only
if those turns leave a reference unclear. Only checkpoints from the past
seven days are eligible. No eligible checkpoint means the context gap remains;
disclose it rather than guessing or retrieving older history.

```sql
SELECT checkpoint_number, title, overview, created_at
FROM checkpoints
WHERE session_id = '<SESSION_ID>'
  AND julianday(created_at) BETWEEN julianday('now', '-7 days')
                               AND julianday('now')
ORDER BY julianday(created_at) DESC, checkpoint_number DESC
LIMIT 1
```

Open with the session name as a level-1 heading and a quoted line carrying the
exchange date and time in the user's local timezone, then briefly cover
**Objective**, **Recent work**, **Decisions**, and **Unfinished** as level-3
headings, and close with a horizontal rule. Stay within retrieved coverage.
Separate reported work from proposals and state any user action actually
requested. A checkpoint supplies older context; it does not replace a newer
prompt or response.
