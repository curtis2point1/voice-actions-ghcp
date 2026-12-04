# Five Latest Session Summaries

Select the five most recently active other sessions, then display that set
in chronological order: oldest activity first, newest last. "All" is a bounded
overview, not permission to scan or summarize every session.

## Retrieve Once

Run the query below with the current summarizer session excluded. It returns
at most four turns per session, 20 rows total, with session metadata. Do not
run discovery first or issue five single-session queries.

Query only the past seven days. If fewer than five distinct session IDs are
returned, summarize only those available and state the count. If empty,
report no eligible history in the past seven days. Do not widen or retry.

Keep the four-turn cap per session for this overview. Do not automatically
expand histories, retrieve checkpoints, or load single-session references.
If a prompt or reference remains unclear, disclose the gap in that session's
section. Do not change the remembered single-session selection.

```sql
WITH selected AS (
  SELECT s.id, s.summary,
         MAX(julianday(t.timestamp)) AS latest_activity_jd
  FROM sessions AS s
  JOIN turns AS t ON t.session_id = s.id
  WHERE s.id <> '<CURRENT_SESSION_ID>'
    AND julianday(t.timestamp) BETWEEN julianday('now', '-7 days')
                                   AND julianday('now')
  GROUP BY s.id, s.summary
  ORDER BY latest_activity_jd DESC, s.id ASC
  LIMIT 5
),
ranked AS (
  SELECT s.id AS session_id, s.summary, s.latest_activity_jd,
         t.turn_index, t.user_message, t.assistant_response, t.timestamp,
         ROW_NUMBER() OVER (
           PARTITION BY s.id
           ORDER BY julianday(t.timestamp) DESC, t.turn_index DESC
         ) AS turn_rank
  FROM selected AS s
  JOIN turns AS t ON t.session_id = s.id
  WHERE julianday(t.timestamp) BETWEEN julianday('now', '-7 days')
                                  AND julianday('now')
)
SELECT session_id, summary,
       strftime('%Y-%m-%dT%H:%M:%fZ',
                latest_activity_jd) AS latest_activity_utc,
       turn_index, user_message, assistant_response, timestamp
FROM ranked
WHERE turn_rank <= 4
ORDER BY latest_activity_jd ASC, session_id ASC,
         julianday(timestamp) ASC, turn_index ASC
LIMIT 20
```

## Output: One Markdown Section Per Session

Use headings rather than a wide table: each section must accommodate a
plain-language explanation and any pending decision. Aim for 60-100 words
per session, allowing more only for material qualifications or approval
consequences. Do not omit a selected session just because its response is
missing. Interpret each session independently; never mix their evidence.

Begin with "Latest five other sessions from the past seven days, oldest to
newest." Adjust the count if fewer than five are available. Then repeat this
template in query order:

```markdown
# <Session name>
> <Date>, <time> <local timezone label>

### Prompt
<Latest substantive request in plain language.>

### Response
<Corresponding response explained, or explicitly missing.>

### Status
<Answered or unfinished work and any requested user action.>

---
```

The quoted line carries latest conversation activity in the user's local
timezone, which determines ordering, not necessarily the substantive prompt's
timestamp. If names repeat, append distinguishing session IDs to those
headings. If there is no substantive prompt in the four retrieved turns, state
that limitation. Do not infer live execution from activity or an absent
response. Keep each section's closing horizontal rule so sessions stay visually
separated.
