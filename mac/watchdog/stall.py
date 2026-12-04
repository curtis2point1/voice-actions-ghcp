"""stall.py: the Copilot stall watchdog's pure part (specs/archive/copilot-stall-watchdog.md, step 1).

Copilot CLI writes no event while a model call runs and has no timeout of its own, so a call whose
reply never comes looks, in its session's events.jsonl, like an assistant.turn_start with nothing
after it. Tracker follows one session's events, per agent (the main agent, or a subagent by its
agentId), and says which calls have been outstanding too long.

A call is outstanding from its agent's assistant.turn_start until one of these (Evidence, point 2):
  - that agent's session.usage_record (its reply: "replied") or assistant.turn_end with no record
    first (cut off, as by Esc: "interrupted");
  - an abort, which carries no agentId and ends every agent's call ("interrupted");
  - a session.shutdown, session.start or session.resume, which end every call: a resumed session's
    old calls belong to a process that has gone ("ended");
  - a subagent.* event carrying that agentId, other than started, configured and selected ("ended").
assistant.message never ends a call: Copilot writes synthetic ones, with their own tool calls,
inside a call still waiting for its reply. An agent with one of its own tools open isn't waiting on
the model, so its call is never due.

Only structure leaves reduce(): type, time, id, agent, the tool call's id and a subagent's name. The
rest of each line, the conversation's private text, is dropped there and never kept or logged.
Standard library only, on /usr/bin/python3 -I (3.9). Tested by test_stall.py.
"""
import calendar
import json
import os
import re

TAIL_BYTES = 256 * 1024
OPENING = {"subagent.started", "subagent.configured", "subagent.selected"}
SESSION_ENDS = {"session.shutdown", "session.start", "session.resume"}
TOOL_EVENTS = {"tool.execution_start", "tool.execution_complete"}
STAMP = re.compile(r"(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.(\d+))?(Z|[+-]\d\d:?\d\d)?\Z")


def parse_time(text):
    """Seconds since 1970 from an ISO 8601 timestamp as Copilot writes them ("…T13:55:14.165Z"),
    or None."""
    match = STAMP.match(text) if isinstance(text, str) else None
    if not match:
        return None
    y, mo, d, h, mi, s, frac, zone = match.groups()
    t = calendar.timegm((int(y), int(mo), int(d), int(h), int(mi), int(s), 0, 0, 0))
    if frac:
        t += int(frac) / 10 ** len(frac)
    if zone and zone != "Z":
        sign = 1 if zone[0] == "+" else -1
        digits = zone[1:].replace(":", "")
        t -= sign * (int(digits[:2]) * 3600 + int(digits[2:]) * 60)
    return t


def reduce(line):
    """One events.jsonl line as {type, t, id, agent, tool, name}, or None for a line that isn't an
    event with a type and a time. agent is "" for the main agent; tool is the toolCallId of a
    tool.* or subagent.* event; name a subagent.started's agentName. Nothing else is kept."""
    try:
        record = json.loads(line)
    except (ValueError, UnicodeDecodeError):
        return None
    if not isinstance(record, dict) or not isinstance(record.get("type"), str):
        return None
    t = parse_time(record.get("timestamp"))
    if t is None:
        return None
    data = record.get("data") if isinstance(record.get("data"), dict) else {}
    kind = record["type"]
    agent = record.get("agentId") if isinstance(record.get("agentId"), str) else ""
    tool = data.get("toolCallId") if kind in TOOL_EVENTS or kind.startswith("subagent.") else None
    name = data.get("agentName") if kind == "subagent.started" else None
    return {"type": kind, "t": t, "id": record.get("id") if isinstance(record.get("id"), str) else None,
            "agent": agent, "tool": tool if isinstance(tool, str) else None,
            "name": name if isinstance(name, str) else None}


class Call:
    """One agent's outstanding model call: when and which assistant.turn_start began it, and how far
    its warning has got (alerting while one is being said, warned once it has been)."""

    def __init__(self, agent, start, event_id):
        self.agent, self.start, self.id = agent, start, event_id
        self.alerting = self.warned = self.notified = False


class Tracker:
    """One session's agents, fed its events in the file's order (never sorted by time)."""

    def __init__(self):
        self.calls = {}   # agent: Call
        self.tools = {}   # agent: {toolCallId}
        self.names = {}   # agentId: agentName

    def feed(self, event):
        """Take one reduced event; returns [(Call, how, end time)] for the calls it ended."""
        if event is None:
            return []
        kind, agent, t = event["type"], event["agent"], event["t"]
        if kind in SESSION_ENDS:
            return self._end_all("ended", t)
        if kind == "abort":
            return self._end_all("interrupted", t)
        if kind == "subagent.started" and agent and event["name"]:
            self.names[agent] = event["name"]
        if kind == "assistant.turn_start":
            ended = self._end(agent, "ended", t)
            self.calls[agent] = Call(agent, t, event["id"])
            self.tools.pop(agent, None)
            return ended
        if kind == "session.usage_record":
            return self._end(agent, "replied", t)
        if kind == "assistant.turn_end":
            self.tools.pop(agent, None)
            return self._end(agent, "interrupted", t)
        if kind == "tool.execution_start" and event["tool"]:
            self.tools.setdefault(agent, set()).add(event["tool"])
        elif kind == "tool.execution_complete" and event["tool"]:
            self.tools.get(agent, set()).discard(event["tool"])
        elif kind.startswith("subagent.") and kind not in OPENING and agent:
            self.tools.pop(agent, None)
            return self._end(agent, "ended", t)
        return []

    def _end(self, agent, how, t):
        call = self.calls.pop(agent, None)
        return [(call, how, t)] if call else []

    def _end_all(self, how, t):
        ended = [(call, how, t) for call in self.calls.values()]
        self.calls, self.tools = {}, {}
        return ended

    def due(self, now, threshold):
        """The calls outstanding for threshold seconds or more, with no tool of their own open, that
        are neither warned nor being warned now: oldest first."""
        found = [c for c in self.calls.values()
                 if not c.warned and not c.alerting and not self.tools.get(c.agent) and now - c.start >= threshold]
        return sorted(found, key=lambda c: c.start)

    def agent_name(self, agent):
        """A subagent's agentName from its subagent.started, or None for the main agent or one not seen."""
        return self.names.get(agent) if agent else None


class Tail:
    """New complete lines of one growing file: on first sight its last TAIL_BYTES (the first,
    partial line dropped), then only what was appended. A new inode or a shorter file starts again,
    and says so (reset), so the caller starts a new Tracker. A file that can't be read gives
    nothing."""

    def __init__(self, path, tail_bytes=TAIL_BYTES):
        self.path, self.tail_bytes = path, tail_bytes
        self.inode = self.offset = None
        self.partial = b""

    def read(self):
        """(reset, [complete lines as bytes])."""
        try:
            st = os.stat(self.path)
        except OSError:
            return False, []
        reset = False
        if self.inode is not None and (st.st_ino != self.inode or st.st_size < self.offset):
            self.inode = self.offset = None
            self.partial = b""
            reset = True
        try:
            with open(self.path, "rb") as f:
                if self.inode is None:
                    # From the seek, by what was dropped, never from the stat's size: the file can
                    # grow between the stat and the read, and the offset must match what was read.
                    start = max(0, st.st_size - self.tail_bytes)
                    f.seek(start)
                    data = f.read()
                    if start > 0:
                        cut = data.find(b"\n")
                        dropped = cut + 1 if cut >= 0 else len(data)
                        data, start = data[dropped:], start + dropped
                    self.inode, self.offset = st.st_ino, start
                else:
                    f.seek(self.offset)
                    data = f.read()
        except OSError:
            return reset, []
        self.offset += len(data)
        data = self.partial + data
        lines = data.split(b"\n")
        self.partial = lines.pop()
        return reset, [line for line in lines if line.strip()]


def durations(lines):
    """Every completed call's outstanding time, in seconds, from one events.jsonl's lines: from its
    assistant.turn_start to its agent's session.usage_record."""
    tracker = Tracker()
    found = []
    for line in lines:
        for call, how, t in tracker.feed(reduce(line)):
            if how == "replied":
                found.append(t - call.start)
    return found


def percentile(values, share):
    """The value at share (0 to 1) of the sorted values, as the spec's measurement took it."""
    return values[min(len(values) - 1, int(share * len(values)))]


def summary(values):
    """One line: count, median, p95, p99 and max, in seconds."""
    if not values:
        return "calls 0"
    v = sorted(values)
    return "calls %d  median %.1f s  p95 %.1f s  p99 %.1f s  max %.1f s" % (
        len(v), percentile(v, .5), percentile(v, .95), percentile(v, .99), v[-1])


def duration_words(seconds):
    """The threshold as the spoken line says it: "a minute", "2 minutes", "90 seconds"."""
    seconds = int(round(seconds))
    if seconds == 60:
        return "a minute"
    if seconds % 60 == 0:
        return "%d minutes" % (seconds // 60)
    return "%d seconds" % seconds


def warning_line(tab, agent_name, threshold, subagent=False):
    """The spoken and shown warning (decision 3). A subagent whose name wasn't seen (its
    subagent.started was before the tail read) is "a worker in <tab>", so the line never says the
    main agent stalled when it didn't."""
    if agent_name:
        who = "%s's %s" % (tab, agent_name)
    elif subagent:
        who = "A worker in %s" % tab
    else:
        who = tab
    return "%s looks stuck: no reply from Copilot for %s." % (who, duration_words(threshold))
