"""Tests for stall.py, the stall watchdog's pure part (specs/archive/copilot-stall-watchdog.md, step 1), on
made-up events in Copilot CLI 1.0.112's shape. Every content field is a placeholder.
Run: /usr/bin/python3 -I -m unittest discover -s mac/watchdog"""
import json
import os
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)   # -I leaves this folder off sys.path
import stall  # noqa: E402

FIXTURES = os.path.join(HERE, "fixtures")
T0 = stall.parse_time("2026-11-17T13:00:00.000Z")


def ev(kind, at, agent=None, **data):
    """One event line, at seconds after T0, with placeholder content."""
    record = {"type": kind, "id": "%s-%s" % (kind, at), "timestamp": stamp(at),
              "data": dict({"content": "placeholder"}, **data)}
    if agent:
        record["agentId"] = agent
    return json.dumps(record)


def stamp(at):
    whole = int(T0 + at)
    millis = int(round((T0 + at - whole) * 1000))
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(whole)) + ".%03dZ" % millis


def feed(lines):
    """A Tracker fed the lines, and every (agent, how) it ended."""
    tracker, ended = stall.Tracker(), []
    for line in lines:
        ended += [(call.agent, how) for call, how, t in tracker.feed(stall.reduce(line))]
    return tracker, ended


def fixture(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as f:
        return f.read().splitlines()


class ParseTime(unittest.TestCase):
    def test_copilot_stamps(self):
        self.assertAlmostEqual(stall.parse_time("2026-11-17T13:55:14.165Z") - stall.parse_time("2026-11-17T13:55:14.000Z"), 0.165)
        self.assertEqual(stall.parse_time("1970-01-01T00:00:10Z"), 10)
        self.assertEqual(stall.parse_time("1970-01-01T01:00:10+01:00"), 10)

    def test_not_a_stamp(self):
        for text in (None, "", "yesterday", 5, "2026-11-17 13:55:14"):
            self.assertIsNone(stall.parse_time(text))


class Reduce(unittest.TestCase):
    def test_keeps_structure_only(self):
        line = json.dumps({"type": "tool.execution_start", "id": "x1", "agentId": "a1", "timestamp": "2026-11-17T13:00:00.000Z",
                           "data": {"toolCallId": "c1", "toolName": "bash", "arguments": {"command": "secret"}}})
        self.assertEqual(stall.reduce(line), {"type": "tool.execution_start", "t": T0, "id": "x1", "agent": "a1",
                                              "tool": "c1", "name": None})

    def test_subagent_name(self):
        event = stall.reduce(ev("subagent.started", 0, "a1", agentName="ops-generalist", toolCallId="c1"))
        self.assertEqual((event["name"], event["tool"]), ("ops-generalist", "c1"))

    def test_not_an_event(self):
        for line in ("", "{", "[]", '{"type": "x"}', '{"timestamp": "2026-11-17T13:00:00Z"}', b"\xff"):
            self.assertIsNone(stall.reduce(line))


class Rule(unittest.TestCase):
    def test_outstanding_main_call_is_due_once_past_threshold(self):
        tracker, _ = feed([ev("assistant.turn_start", 0)])
        self.assertEqual(tracker.due(T0 + 59, 60), [])
        due = tracker.due(T0 + 60, 60)
        self.assertEqual([c.agent for c in due], [""])
        due[0].warned = True
        self.assertEqual(tracker.due(T0 + 600, 60), [])

    def test_alerting_call_is_not_due(self):
        tracker, _ = feed([ev("assistant.turn_start", 0)])
        tracker.due(T0 + 61, 60)[0].alerting = True
        self.assertEqual(tracker.due(T0 + 70, 60), [])

    def test_ends(self):
        cases = {
            "replied": ([ev("session.usage_record", 1)], [("", "replied")]),
            "turn end": ([ev("assistant.turn_end", 1)], [("", "interrupted")]),
            "abort": ([ev("abort", 1)], [("", "interrupted")]),
            "shutdown": ([ev("session.shutdown", 1)], [("", "ended")]),
            "start": ([ev("session.start", 1)], [("", "ended")]),
            "resume": ([ev("session.resume", 1)], [("", "ended")]),
        }
        for name, (lines, expected) in cases.items():
            with self.subTest(name):
                tracker, ended = feed([ev("assistant.turn_start", 0)] + lines)
                self.assertEqual(ended, expected)
                self.assertEqual(tracker.due(T0 + 600, 60), [])

    def test_synthetic_message_does_not_end_the_call(self):
        tracker, ended = feed([ev("assistant.turn_start", 0), ev("system.notification", 0.004),
                               ev("assistant.message", 0.007),
                               ev("tool.execution_start", 0.009, toolCallId="r1"),
                               ev("tool.execution_complete", 0.010, toolCallId="r1")])
        self.assertEqual(ended, [])
        self.assertEqual([c.agent for c in tracker.due(T0 + 60, 60)], [""])

    def test_own_open_tool_is_never_due(self):
        tracker, _ = feed([ev("assistant.turn_start", 0), ev("tool.execution_start", 1, toolCallId="t1")])
        self.assertEqual(tracker.due(T0 + 3600, 60), [])
        tracker.feed(stall.reduce(ev("tool.execution_complete", 3600, toolCallId="t1")))
        self.assertEqual(len(tracker.due(T0 + 3600, 60)), 1)

    def test_subagent_call_under_open_task_tool(self):
        tracker, _ = feed([
            ev("assistant.turn_start", 0), ev("session.usage_record", 2),
            ev("tool.execution_start", 2, toolCallId="task1"),
            ev("subagent.started", 2, "sub1", agentName="ops-generalist", toolCallId="task1"),
            ev("assistant.turn_start", 3, "sub1"),
        ])
        due = tracker.due(T0 + 70, 60)
        self.assertEqual([c.agent for c in due], ["sub1"])
        self.assertEqual(tracker.agent_name("sub1"), "ops-generalist")
        self.assertIsNone(tracker.agent_name(""))

    def test_subagent_tool_open_is_not_due(self):
        tracker, _ = feed([ev("assistant.turn_start", 0, "sub1"), ev("session.usage_record", 1, "sub1"),
                           ev("tool.execution_start", 1, "sub1", toolCallId="b1")])
        self.assertEqual(tracker.due(T0 + 600, 60), [])

    def test_main_turn_end_does_not_end_a_subagent_call(self):
        tracker, ended = feed([ev("assistant.turn_start", 0, "sub1"), ev("assistant.turn_start", 0),
                               ev("session.usage_record", 1), ev("assistant.turn_end", 1)])
        self.assertEqual(ended, [("", "replied")])
        self.assertEqual([c.agent for c in tracker.due(T0 + 61, 60)], ["sub1"])

    def test_subagent_end_events(self):
        tracker, ended = feed([ev("assistant.turn_start", 0, "sub1"), ev("subagent.failed", 5, "sub1")])
        self.assertEqual(ended, [("sub1", "ended")])
        tracker, ended = feed([ev("assistant.turn_start", 0, "sub1"), ev("subagent.configured", 1, "sub1"),
                               ev("subagent.selected", 1, "sub1")])
        self.assertEqual(ended, [])
        # The main agent's subagent.deselected carries no agentId and ends nothing.
        tracker, ended = feed([ev("assistant.turn_start", 0), ev("subagent.deselected", 5)])
        self.assertEqual(ended, [])

    def test_abort_ends_every_agent(self):
        _, ended = feed([ev("assistant.turn_start", 0), ev("assistant.turn_start", 0, "sub1"), ev("abort", 9)])
        self.assertEqual(sorted(ended), [("", "interrupted"), ("sub1", "interrupted")])

    def test_resume_after_an_open_call(self):
        tracker, ended = feed([ev("assistant.turn_start", 0), ev("session.shutdown", 5), ev("session.resume", 9000)])
        self.assertEqual(ended, [("", "ended")])
        self.assertEqual(tracker.due(T0 + 9100, 60), [])
        tracker, ended = feed([ev("assistant.turn_start", 0), ev("session.resume", 9000)])
        self.assertEqual(ended, [("", "ended")])
        self.assertEqual(tracker.due(T0 + 9100, 60), [])

    def test_file_order_not_time_order(self):
        # turn_end then turn_start at the same millisecond, as at 13:55:14.165Z.
        tracker, ended = feed([ev("assistant.turn_start", 0), ev("session.usage_record", 1),
                               ev("assistant.turn_end", 2), ev("assistant.turn_start", 2)])
        self.assertEqual(ended, [("", "replied")])
        self.assertEqual(len(tracker.due(T0 + 62, 60)), 1)


class Fixtures(unittest.TestCase):
    def test_stall_replay(self):
        lines = fixture("stall-replay.jsonl")
        last_start = stall.parse_time("2026-11-17T13:55:14.165Z")
        tracker, ended = feed(lines[:-2])   # up to the stalled turn_start
        self.assertEqual(tracker.due(last_start + 59.9, 60), [])
        due = tracker.due(last_start + 60, 60)
        self.assertEqual([(c.agent, c.id) for c in due], [("", "e27")])
        due[0].warned = True
        self.assertEqual(tracker.due(last_start + 300, 60), [])
        ended = [(call.agent, how) for line in lines[-2:] for call, how, t in tracker.feed(stall.reduce(line))]
        self.assertEqual(ended, [("", "interrupted")])

    def test_background_pair(self):
        tracker, ended = feed(fixture("background-pair.jsonl"))
        self.assertEqual(tracker.calls, {})
        self.assertEqual(sorted(how for _, how in ended), ["replied"] * 7)   # 3 main calls, 2 for each subagent
        self.assertEqual(tracker.names, {"sub-gen": "ops-generalist", "sub-res": "ops-repo-researcher"})

    def test_background_pair_midway(self):
        lines = fixture("background-pair.jsonl")
        tracker, _ = feed(lines[:13])   # both subagents' first calls and the main's open
        self.assertEqual(sorted(c.agent for c in tracker.due(T0 + 10 ** 9, 60)), ["", "sub-gen", "sub-res"])

    def test_model_events(self):
        # Copilot CLI 1.0.113's model.* lines inside a turn change nothing: the stalled call stays
        # outstanding through them, and the interrupt (turn_end, abort, usage_checkpoint) ends it.
        lines = fixture("model-events.jsonl")
        for line in lines:
            event = stall.reduce(line)
            if event["type"].startswith("model."):
                self.assertEqual((event["tool"], event["name"]), (None, None))
        tracker, ended = feed(lines[:19])   # up to the stalled call's model.* lines
        self.assertEqual(ended, [("", "replied")])
        start = stall.parse_time("2026-11-17T18:21:00.010Z")
        self.assertEqual([c.id for c in tracker.due(start + 60, 60)], ["m15"])
        ended = [(call.agent, how) for line in lines[19:22] for call, how, t in tracker.feed(stall.reduce(line))]
        self.assertEqual(ended, [("", "interrupted")])
        self.assertEqual(tracker.calls, {})
        self.assertEqual(len(stall.durations(lines)), 2)   # the first call and the continued one

    def test_durations(self):
        found = stall.durations(fixture("stall-replay.jsonl"))
        self.assertEqual(len(found), 5)   # the main's first call and the subagent's four; not the stall
        self.assertAlmostEqual(found[0], 7.896, places=3)
        self.assertEqual(stall.summary([]), "calls 0")
        self.assertEqual(stall.summary([1, 2, 3, 4]), "calls 4  median 3.0 s  p95 4.0 s  p99 4.0 s  max 4.0 s")


class Tail(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.dir.name, "events.jsonl")

    def tearDown(self):
        self.dir.cleanup()

    def write(self, text, mode="ab"):
        with open(self.path, mode) as f:
            f.write(text.encode())

    def test_missing_file(self):
        self.assertEqual(stall.Tail(self.path).read(), (False, []))

    def test_first_read_tail_then_appended(self):
        self.write("".join("line%02d\n" % i for i in range(20)))
        tail = stall.Tail(self.path, tail_bytes=30)
        reset, lines = tail.read()
        self.assertFalse(reset)
        self.assertEqual(lines[-1], b"line19")
        self.assertTrue(all(len(line) == 6 for line in lines))   # the partial first line dropped
        self.assertEqual(tail.read(), (False, []))
        self.write("line20\npart")
        self.assertEqual(tail.read(), (False, [b"line20"]))
        self.write("ial\n")
        self.assertEqual(tail.read(), (False, [b"partial"]))

    def test_growth_between_stat_and_read(self):
        # A file over the tail's size that grows between the first read's stat and its read: the
        # offset follows what was read, so the next read gives only what came after, once.
        self.write("".join("line%02d\n" % i for i in range(20)))
        tail = stall.Tail(self.path, tail_bytes=30)
        real_stat = stall.os.stat

        def stat_then_grow(path):
            st = real_stat(path)
            self.write("line20\n")
            return st

        stall.os.stat = stat_then_grow
        try:
            reset, first = tail.read()
        finally:
            stall.os.stat = real_stat
        self.assertEqual(first[-1], b"line20")
        self.write("line21\n")
        self.assertEqual(tail.read(), (False, [b"line21"]))

    def test_truncated_or_replaced(self):
        self.write("a\nb\n")
        tail = stall.Tail(self.path)
        tail.read()
        self.write("c\n", mode="wb")
        self.assertEqual(tail.read(), (True, [b"c"]))
        os.remove(self.path)
        self.write("dd\nee\n")
        reset, lines = tail.read()
        self.assertEqual(lines, [b"dd", b"ee"])


class Words(unittest.TestCase):
    def test_line(self):
        self.assertEqual(stall.warning_line("Coordinator", None, 60),
                         "Coordinator looks stuck: no reply from Copilot for a minute.")
        self.assertEqual(stall.warning_line("Coordinator", "ops-generalist", 120),
                         "Coordinator's ops-generalist looks stuck: no reply from Copilot for 2 minutes.")
        self.assertEqual(stall.duration_words(90), "90 seconds")
        # A subagent whose name wasn't seen is never said as the main agent.
        self.assertEqual(stall.warning_line("Coordinator", None, 60, subagent=True),
                         "A worker in Coordinator looks stuck: no reply from Copilot for a minute.")


if __name__ == "__main__":
    unittest.main()
