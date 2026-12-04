# Recent Sessions

Return a metadata-only selection list from the past seven days. Return only
the sessions available, without widening or retrying against older history.
If empty, report no eligible history in that window. Do not read conversation
content or checkpoints or replace the remembered single-session selection.

```sql
SELECT s.id AS session_id, s.summary, s.cwd,
       strftime('%Y-%m-%dT%H:%M:%fZ',
                MAX(julianday(t.timestamp))) AS latest_activity_utc
FROM sessions AS s
JOIN turns AS t ON t.session_id = s.id
WHERE s.id <> '<CURRENT_SESSION_ID>'
  AND julianday(t.timestamp) BETWEEN julianday('now', '-7 days')
                                AND julianday('now')
GROUP BY s.id, s.summary, s.cwd
ORDER BY MAX(julianday(t.timestamp)) DESC, s.id ASC
LIMIT 10
```

Return a compact table: **Session | Latest activity (local time) | ID**.
Keep the query's newest-first order. Include working directories only when
useful for distinguishing sessions. Query values ending in `Z` are UTC;
convert them to the user's local timezone and label it.
