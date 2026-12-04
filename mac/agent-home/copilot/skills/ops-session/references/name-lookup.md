# Name Lookup

Resolve metadata for sessions active in the past seven days before reading
turns. Try the exact-name query first.
Replace `<NAME>` inside its quoted literal, doubling embedded apostrophes.

- One row resolves the target; multiple rows require user selection.
  Present names, activity times with timezone, and distinguishing IDs or cwd.
- Eleven rows means the display limit was exceeded: show at most ten and
  request a more specific name or ID without claiming the list is complete.
- No exact match permits the bounded close-name search below.

```sql
SELECT s.id AS session_id, s.summary, s.cwd,
       strftime('%Y-%m-%dT%H:%M:%fZ',
                MAX(julianday(t.timestamp))) AS latest_activity_utc
FROM sessions AS s
JOIN turns AS t ON t.session_id = s.id
WHERE s.summary = '<NAME>'
  AND julianday(t.timestamp) BETWEEN julianday('now', '-7 days')
                                AND julianday('now')
GROUP BY s.id, s.summary, s.cwd
ORDER BY julianday(latest_activity_utc) DESC, s.id ASC
LIMIT 11
```

For close-name search, replace only `WHERE s.summary = '<NAME>'` with the
following predicate. `instr` treats the name as literal text, not a wildcard
pattern. Keep the existing timestamp filter and grouping unchanged. Apply the
same resolution and ambiguity rules.

```sql
WHERE instr(lower(COALESCE(s.summary, '')), lower('<NAME>')) > 0
```

Do not search an empty name. If the close-name search is empty, report no
match in the past seven days and ask for a name or ID; do not widen the window
or scan conversation text. Activity values ending in `Z` are UTC; display them
in the user's local timezone with its label.
