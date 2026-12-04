"""Tests for recover.py, the stall watchdog's recovery (specs/archive/copilot-stall-recovery.md, step 3), on
made-up screens in fixtures/screens/ (built from the probe's status-line shapes, never a live tab's)
and a fake io that records what would be typed.
Run: /usr/bin/python3 -I -m unittest discover -s mac/watchdog"""
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)   # -I leaves this folder off sys.path
import recover  # noqa: E402

SCREENS = os.path.join(HERE, "fixtures", "screens")
LISTENER = os.path.join(os.path.dirname(HERE), "listener", "Tests", "VoiceCoreTests", "Fixtures")


def screen(name, folder=SCREENS):
    with open(os.path.join(folder, name), encoding="utf-8", newline="") as f:
        return f.read()


class Screen(unittest.TestCase):
    def test_status_shapes(self):
        cases = {
            "working-zero.vt": ("working", 0),
            "working-kib.vt": ("working", 1126),
            "working-more.vt": ("working", 5530),
            "working-draft.vt": ("working", 1126),
            "working-above.vt": ("working", 2048),
            "one-esc.vt": ("working", 2048),
            "waiting.vt": ("waiting", 1434),
            "idle.vt": ("idle", None),
            "lookalike.vt": ("idle", None),
            "unfamiliar.vt": (None, None),
            "no-box.vt": (None, None),
        }
        for name, expected in cases.items():
            with self.subTest(name):
                self.assertEqual(recover.status_line(screen(name)), expected)

    def test_counter_is_working_only(self):
        self.assertEqual(recover.counter(screen("working-zero.vt")), 0)
        self.assertEqual(recover.counter(screen("working-more.vt")), 5530)
        for name in ("waiting.vt", "idle.vt", "lookalike.vt", "unfamiliar.vt", "no-box.vt"):
            with self.subTest(name):
                self.assertIsNone(recover.counter(screen(name)))
        for text in ("", None, "\x1b[0m"):
            self.assertIsNone(recover.counter(text))

    def test_input_line(self):
        self.assertEqual(recover.input_line(screen("working-kib.vt")), "empty")
        self.assertEqual(recover.input_line(screen("working-draft.vt")), "typed")
        self.assertEqual(recover.input_line(screen("no-box.vt")), "unreadable")
        self.assertEqual(recover.input_line(""), "unreadable")

    def test_input_line_matches_the_listener(self):
        # The listener's own fixtures for copilotInputLine (VoiceCore's SuggestionTests).
        self.assertEqual(recover.input_line(screen("copilot-input-empty.vt", LISTENER)), "empty")
        self.assertEqual(recover.input_line(screen("copilot-input-after.vt", LISTENER)), "empty")
        self.assertEqual(recover.input_line(screen("copilot-input-draft.vt", LISTENER)), "typed")

    def test_nothing_but_the_classes_leaves(self):
        for name in os.listdir(SCREENS):
            kind, count = recover.status_line(screen(name))
            self.assertIn(kind, ("working", "waiting", "idle", None))
            self.assertTrue(count is None or isinstance(count, int))
            self.assertIn(recover.input_line(screen(name)), ("empty", "typed", "unreadable"))


class Freezing(unittest.TestCase):
    def test_clock(self):
        f = recover.Frozen()
        self.assertIsNone(f.frozen_s())
        self.assertIsNone(f.observe(0, 10))
        self.assertEqual(f.frozen_s(), 0)
        self.assertIsNone(f.observe(0, 40))
        self.assertEqual(f.frozen_s(), 30)
        self.assertIsNone(f.observe(0, 45))
        # Moved, seen at 60: the freeze is 35 s, from the first sample at 0 bytes to the last one,
        # never counting the gap before the sample that saw it move (a poll another tab held up).
        self.assertEqual(f.observe(1126, 60), (35, 0))
        self.assertEqual(f.frozen_s(), 0)

    def test_unreadable_restarts_the_clock(self):
        f = recover.Frozen()
        f.observe(5, 0)
        self.assertIsNone(f.observe(None, 30))
        self.assertIsNone(f.frozen_s())
        self.assertIsNone(f.observe(5, 35))   # the same value, but the clock starts again
        f.observe(5, 60)
        self.assertEqual(f.frozen_s(), 25)

    def test_decide(self):
        self.assertEqual(recover.decide(119, 100, 120, 60), "wait")
        self.assertEqual(recover.decide(120, 59, 120, 60), "wait")   # the counter moved in the last minute
        self.assertEqual(recover.decide(120, 60, 120, 60), "go")
        self.assertEqual(recover.decide(3600, 10, 120, 60), "wait")  # moving, however old
        self.assertEqual(recover.decide(120, None, 120, 60), "unreadable")
        self.assertEqual(recover.decide(100, None, 120, 60), "wait")


def ev(kind, agent=""):
    return {"type": kind, "t": 0, "id": None, "agent": agent, "tool": None, "name": None}


INTERRUPT = [ev("assistant.turn_end"), ev("abort"), ev("session.usage_checkpoint")]


def answers(*values):
    """A read that gives each value in turn, then the last one again."""
    values = list(values)
    return lambda: values.pop(0) if len(values) > 1 else values[0]


class FakeIO:
    """Each read answers from a script (a value, or a callable for one that changes); every send and
    mark is recorded. late: the events read once the input box has been read twice (the last look
    before "continue")."""

    def __init__(self, batches=None, inputs=("empty", "empty"), outstanding=True, alive=True, waiting=False,
                 front=False, recording=False, queued=False, late=()):
        self.batches = list(batches if batches is not None else [INTERRUPT])
        self.inputs = list(inputs)
        self.answers = {"outstanding": outstanding, "alive": alive, "waiting": waiting, "front": front,
                        "recording": recording, "queued": queued}
        self.late, self.reads = list(late), 0
        self.typed, self.marked, self.slept = [], False, 0.0

    def answer(self, name):
        value = self.answers[name]
        return value() if callable(value) else value

    def outstanding(self):
        return self.answer("outstanding")

    def queued(self):
        return self.answer("queued")

    def session_alive(self):
        return self.answer("alive")

    def permission_waiting(self):
        return self.answer("waiting")

    def front(self):
        return self.answer("front")

    def recording(self):
        return self.answer("recording")

    def input_line(self):
        self.reads += 1
        return self.inputs.pop(0)

    def events(self):
        if self.reads >= 2 and self.late:
            late, self.late = self.late, []
            return late
        return self.batches.pop(0) if self.batches else []

    def send(self, text):
        self.typed.append(text)

    def sleep(self, seconds):
        self.slept += seconds

    def mark(self):
        self.marked = True
        self.typed.append("<mark>")


ESCS = [recover.ESC, recover.ESC]


class Run(unittest.TestCase):
    def test_recovered_and_continued(self):
        io = FakeIO()
        self.assertEqual(recover.run(io), recover.Result("recovered", None, True, True))
        self.assertEqual(io.typed, ESCS + ["<mark>", "continue", "\r"])

    def test_two_sends_never_one(self):
        io = FakeIO()
        recover.run(io)
        self.assertNotIn("\x1b\x1b", io.typed)
        self.assertEqual(io.typed[:2], ["\x1b", "\x1b"])

    def test_call_ended(self):
        io = FakeIO(outstanding=False)
        self.assertIsNone(recover.run(io))
        self.assertEqual(io.typed, [])
        io = FakeIO(outstanding=answers(True, False))   # it ended while the screen was read
        self.assertIsNone(recover.run(io))
        self.assertEqual(io.typed, [])

    def test_front_or_take_just_before_the_escs_waits(self):
        for kwargs, reason in (({"front": True}, "front"), ({"recording": True}, "recording")):
            with self.subTest(reason):
                io = FakeIO(**kwargs)
                self.assertEqual(recover.run(io), recover.Result("wait", reason, False, False))
                self.assertEqual(io.typed, [])

    def test_refused_before_the_escs(self):
        for kwargs, reason in (({"alive": False}, "session-gone"), ({"waiting": True}, "permission-waiting")):
            with self.subTest(reason):
                io = FakeIO(**kwargs)
                self.assertEqual(recover.run(io), recover.Result("recover-failed", reason, False, False))
                self.assertEqual(io.typed, [])

    def test_no_interrupt(self):
        io = FakeIO(batches=[[ev("assistant.turn_end")]])   # a turn end and no abort
        self.assertEqual(recover.run(io), recover.Result("recover-failed", "no-interrupt", True, False))
        self.assertEqual(io.typed, ESCS)
        self.assertGreaterEqual(io.slept, recover.INTERRUPT_WAIT_S)

    def test_abort_before_turn_end_is_not_the_interrupt(self):
        io = FakeIO(batches=[[ev("abort"), ev("assistant.turn_end")]])
        self.assertEqual(recover.run(io).reason, "no-interrupt")

    def test_queued_prompt_goes_on(self):
        for went_on in ("user.message", "assistant.turn_start"):
            with self.subTest(went_on):
                io = FakeIO(batches=[INTERRUPT, [ev(went_on)]])
                self.assertEqual(recover.run(io), recover.Result("recovered", "queued", True, False))
                self.assertEqual(io.typed, ESCS)

    def test_queued_in_the_same_read(self):
        io = FakeIO(batches=[INTERRUPT + [ev("user.message"), ev("assistant.turn_start")]])
        self.assertEqual(recover.run(io).reason, "queued")

    def test_queued_during_the_call(self):
        io = FakeIO(queued=True)
        self.assertEqual(recover.run(io), recover.Result("recovered", "queued", True, False))
        self.assertEqual(io.typed, ESCS)
        # One read only after the Escs, before the abort.
        io = FakeIO(batches=[[ev("user.message")] + INTERRUPT])
        self.assertEqual(recover.run(io), recover.Result("recovered", "queued", True, False))
        self.assertEqual(io.typed, ESCS)

    def test_a_prompt_in_the_last_look_gets_no_continue(self):
        for kind in ("user.message", "assistant.turn_start"):
            with self.subTest(kind):
                io = FakeIO(late=[ev(kind)])
                self.assertEqual(recover.run(io), recover.Result("recovered", "queued", True, False))
                self.assertEqual(io.typed, ESCS)
        io = FakeIO(late=[ev("assistant.turn_start", "sub1")])   # a subagent's doesn't count
        self.assertEqual(recover.run(io).continued, True)

    def test_a_subagent_going_on_is_not_the_turn(self):
        io = FakeIO(batches=[INTERRUPT, [ev("assistant.turn_start", "sub1"), ev("user.message", "sub1")]])
        self.assertEqual(recover.run(io).continued, True)
        # Nor does a subagent's own turn end and abort make the interrupt.
        io = FakeIO(batches=[[ev("assistant.turn_end", "sub1"), ev("abort", "sub1")]])
        self.assertEqual(recover.run(io).reason, "no-interrupt")

    def test_draft_interrupted_not_continued(self):
        io = FakeIO(inputs=("typed",))
        self.assertEqual(recover.run(io), recover.Result("recovered", "draft", True, False))
        self.assertEqual(io.typed, ESCS)
        io = FakeIO(inputs=("unreadable",))
        self.assertEqual(recover.run(io), recover.Result("recovered", "input-unreadable", True, False))
        self.assertEqual(io.typed, ESCS)

    def test_checks_again_before_continue(self):
        cases = (({"front": answers(False, True)}, "front"), ({"recording": answers(False, True)}, "recording"))
        for kwargs, reason in cases:
            with self.subTest(reason):
                io = FakeIO(**kwargs)
                self.assertEqual(recover.run(io), recover.Result("recover-failed", reason, True, False))
                self.assertEqual(io.typed, ESCS)
        io = FakeIO(alive=answers(True, False))   # alive before the Escs, gone after
        self.assertEqual(recover.run(io), recover.Result("recover-failed", "session-gone", True, False))
        self.assertEqual(io.typed, ESCS)
        io = FakeIO(inputs=("empty", "typed"))   # text typed in between
        self.assertEqual(recover.run(io), recover.Result("recover-failed", "draft", True, False))
        self.assertEqual(io.typed, ESCS)

    def test_permission_after_the_escs(self):
        io = FakeIO(waiting=answers(False, True))
        self.assertEqual(recover.run(io), recover.Result("recover-failed", "permission-waiting", True, False))
        self.assertEqual(io.typed, ESCS)


class Lines(unittest.TestCase):
    def test_every_outcome_has_a_line(self):
        R = recover.Result
        self.assertEqual(recover.outcome_line("Alpha", R("recovered", None, True, True)),
                         "Alpha was stuck: interrupted, and continue sent.")
        self.assertEqual(recover.outcome_line("Alpha", R("recovered", "draft", True, False)),
                         "Alpha was stuck: interrupted, and its draft kept.")
        self.assertEqual(recover.outcome_line("Alpha", R("recovered", "queued", True, False)),
                         "Alpha was stuck: interrupted, and its queued prompt is running.")
        self.assertEqual(recover.outcome_line("Alpha", R("recover-failed", "no-interrupt", True, False)),
                         "Alpha is still stuck: the interrupt didn't take.")
        self.assertEqual(recover.outcome_line("Alpha", R("recover-failed", "counter-unreadable", False, False)),
                         "Alpha looks stuck, but nothing was typed: its screen couldn't be read.")
        self.assertEqual(recover.outcome_line("Alpha", R("recover-failed", "front", True, False)),
                         "Alpha was stuck: interrupted, but not continued: it came to the front.")
        for reason in recover.WHY:
            for keys in (True, False):
                self.assertTrue(recover.outcome_line("A", R("recover-failed", reason, keys, False)).startswith("A "))
        self.assertEqual(recover.again_line("Alpha"), "Alpha stalled again.")

    def test_again(self):
        self.assertFalse(recover.stalled_again(None, 1000))
        self.assertTrue(recover.stalled_again(1000, 1599))
        self.assertFalse(recover.stalled_again(1000, 1600))


class Requests(unittest.TestCase):
    def test_va_send_rule(self):
        with tempfile.TemporaryDirectory() as run:
            folder = os.path.join(run, "pending", "supa-aaa")
            os.makedirs(folder)

            def put(name, data):
                with open(os.path.join(folder, name), "w") as f:
                    f.write(data if isinstance(data, str) else json.dumps(data))

            alive = lambda pid: pid == 4242   # noqa: E731
            self.assertFalse(recover.request_waiting(run, "supa-aaa", 10000, alive))
            put("a.json", {"pid": 99, "at": 9000})       # its hook has gone
            put("b.json", {"pid": 4242, "at": 5000})     # too old
            put("c.json", {"pid": 1, "at": 9900})
            put("d.json", "{")
            self.assertFalse(recover.request_waiting(run, "supa-aaa", 10000, alive))
            put("e.json", {"pid": 4242, "at": 9000.5})
            self.assertTrue(recover.request_waiting(run, "supa-aaa", 10000, alive))
            self.assertFalse(recover.request_waiting(run, "supa-bbb", 10000, alive))


class Take(unittest.TestCase):
    def test_speech_queue_rule(self):
        commands = {4242: "/x/mac/build/release/va-listen", 77: "/usr/bin/vim"}
        command_of = commands.get
        with tempfile.TemporaryDirectory() as run:
            self.assertFalse(recover.take_live(run, command_of))   # no marker
            for data, live in (({"pid": 4242, "button": "A", "at": 1.0}, True),
                               ({"pid": 77, "button": "A", "at": 1.0}, False),     # a reused pid
                               ({"pid": 999, "button": "A", "at": 1.0}, False),    # a crashed listener
                               ({"pid": 1}, False), ({}, False), ("", False), ("{", False)):
                with self.subTest(data):
                    with open(os.path.join(run, "recording"), "w") as f:
                        f.write(data if isinstance(data, str) else json.dumps(data))
                    self.assertEqual(recover.take_live(run, command_of), live)


class Report(unittest.TestCase):
    def test_summary(self):
        lines = [json.dumps(r) for r in [
            {"day": "2026-11-17", "at": "19:00:00", "action": "warned", "tab": "Alpha"},
            {"day": "2026-11-17", "at": "19:01:05", "action": "recovered", "tab": "Alpha", "outstanding_s": 125.0,
             "frozen_s": 61.0, "bytes": 0, "rung": "b", "keys": True, "continued": True},
            {"day": "2026-11-17", "at": "19:02:00", "action": "recover-failed", "tab": "Bravo", "outstanding_s": 121.0,
             "frozen_s": None, "bytes": None, "rung": "b", "reason": "counter-unreadable", "keys": False,
             "continued": False},
            {"day": "2026-11-17", "at": "19:03:00", "action": "near-miss", "tab": "Alpha", "outstanding_s": 50.0,
             "frozen_s": 32.0, "bytes": 1126, "reason": "moved"},
            {"day": "2026-11-17", "at": "19:04:00", "action": "near-miss", "tab": "Bravo", "outstanding_s": 70.0,
             "frozen_s": 45.0, "bytes": 0, "reason": "replied"},
        ]] + ["not json"]
        text = recover.report(lines)
        self.assertIn("recovered       continued            1", text)
        self.assertIn("recover-failed  counter-unreadable   1", text)
        self.assertIn("near-miss       moved                1", text)
        self.assertIn("2026-11-17 19:01:05  Alpha  call 125.0 s  frozen 61.0 s  0 bytes  rung b  recovered, continued",
                      text)
        misses = text.split("near misses, longest freeze first\n")[1].splitlines()
        self.assertEqual([m.split()[0] for m in misses], ["45.0", "32.0"])
        self.assertNotIn("warned", text)

    def test_empty(self):
        self.assertEqual(recover.report([]), "counts\n  none\nrecoveries\n  none\nnear misses, longest freeze first\n  none")


if __name__ == "__main__":
    unittest.main()
