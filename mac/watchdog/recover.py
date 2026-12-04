"""recover.py: the Copilot stall watchdog's recovery, its pure part (specs/archive/copilot-stall-recovery.md, step 2).

A main-agent call stalled past VA_WATCHDOG_RECOVER_S (120 s), with no tool open, whose screen byte
counter hasn't moved for VA_WATCHDOG_FROZEN_S (60 s), is interrupted with two Escs (two zmx sends
about 0.3 s apart: one Esc only arms the interrupt, and one send of both doesn't interrupt), and,
once the interrupt shows in events.jsonl (the main assistant.turn_end, then abort) and the turn has
stopped, given "continue" and Return. bin/va-watchdog does the reading, typing and logging through a
small interface (run's io); this module decides.

The screen holds private conversation text. Only two classes leave its reads here: the status
line's byte counter (counter: a number of bytes, or None) and the input box's state (input_line:
"empty", "typed" or "unreadable"). Nothing else is returned, kept or logged.
Standard library only, on /usr/bin/python3 -I (3.9). Tested by test_recover.py.
"""
import collections
import glob
import json
import os
import re

ESC = "\x1b"
ESC_GAP_S = 0.3          # between the two Escs: the probe's window is under about 0.5 s
INTERRUPT_WAIT_S = 3.0   # for the interrupt to show (the probe saw 60 ms)
SETTLE_S = 1.5           # then for a queued prompt to start by itself (the probe saw 0.2 s)
STEP_S = 0.2
RETURN_GAP_S = 0.1       # between "continue" and its Return, as va-send's pieces
AGAIN_S = 600            # rung (d): a new stall this soon after a recovery gets no keys
REQUEST_KEEP_S = 3600    # va-send's: a permission request older than this is a leftover

# The terminal's escape codes, as VoiceCore's visibleText drops them: CSI (ESC [ ... a final byte
# from @ to ~), OSC (ESC ] ... BEL or ESC and one more), and any other two-byte escape.
ESCAPES = re.compile("\x1b(?:\\[[^\x40-\x7e]*[\x40-\x7e]?|\\][^\x07\x1b]*(?:\x07|\x1b.?)?|.?)", re.S)
LINE_BREAK = re.compile("\r\n|\n|\r")
# The status line in the probe's shapes: a glyph (it cycles), "Working" or "Waiting for background
# agents", an optional "· N unit", then the key hint ("ctrl+c interrupt", "ctrl+c stop agents", or
# "esc again to edit prompt" after one Esc). "Working" with no count is 0 bytes.
STATUS = re.compile(r"\S\s+(Working|Waiting for background agents)"
                    r"(?:\s+·\s+(\d+(?:\.\d+)?)\s*(B|KiB|MiB|GiB))?\s+(?:ctrl\+c|esc)\b")
UNITS = {"B": 1, "KiB": 1024, "MiB": 1024 ** 2, "GiB": 1024 ** 3}
IDLE = re.compile(r"open sidebar|\b(?:Interactive|Plan|Autopilot) ·")


def visible_lines(screen):
    """A `zmx history --vt` screen's lines with the escape codes dropped, each trimmed."""
    return [ESCAPES.sub("", line).strip() for line in LINE_BREAK.split(screen or "")]


def input_box(lines):
    """(top, bottom), the indexes of the last input box's ╻ and ╹ lines, with only ┃ lines between
    and at least one of them; or None. VoiceCore's copilotInputLine, ported."""
    bottoms = [i for i, line in enumerate(lines) if line.startswith("╹")]
    if not bottoms:
        return None
    bottom = bottoms[-1]
    top = bottom - 1
    while top >= 0 and lines[top].startswith("┃"):
        top -= 1
    if top < 0 or top >= bottom - 1 or not lines[top].startswith("╻"):
        return None
    return top, bottom


def input_line(screen):
    """The input box's state: "empty", "typed" (a draft: its text never leaves here) or
    "unreadable" (no box in the shape the fixtures show)."""
    lines = visible_lines(screen)
    box = input_box(lines)
    if box is None:
        return "unreadable"
    top, bottom = box
    return "typed" if any(line[1:].strip() for line in lines[top + 1:bottom]) else "empty"


def status_line(screen):
    """(kind, bytes): ("working", n) or ("waiting", n) for a status line in the probe's shapes,
    ("idle", None) for the hints line, or (None, None) when it can't be read. The line is looked for
    below the input box and in the two lines just above it, and nowhere else."""
    lines = visible_lines(screen)
    box = input_box(lines)
    if box is None:
        return None, None
    top, bottom = box
    below = lines[bottom + 1:]
    for line in below + lines[max(0, top - 2):top]:
        found = STATUS.match(line)
        if found:
            kind = "working" if found.group(1) == "Working" else "waiting"
            count = int(round(float(found.group(2)) * UNITS[found.group(3)])) if found.group(2) else 0
            return kind, count
    first = next((line for line in below if line), "")
    return ("idle", None) if IDLE.search(first) else (None, None)


def counter(screen):
    """The bytes a "Working" status line shows (0 with no count), or None for any other screen:
    idle, "Waiting for background agents" (its bytes may be a subagent's) or unreadable."""
    kind, count = status_line(screen)
    return count if kind == "working" else None


class Frozen:
    """One main-agent call's counter, sampled at each poll. The clock starts at the first sample
    that shows a value and restarts when the value changes or a sample can't be read, and a freeze
    is measured only between samples that saw it (since to last), never across the gap before the
    sample that saw it move, so it can only under-count the time the counter has been still."""

    def __init__(self):
        self.value = self.since = self.last = None

    def observe(self, value, now):
        """Take a sample (bytes, or None when unreadable). Returns (frozen seconds, the bytes it was
        frozen at) when the value just moved, else None."""
        if value is None:
            self.value = self.since = self.last = None
            return None
        if self.value is None:
            self.value, self.since, self.last = value, now, now
            return None
        if value != self.value:
            moved = (self.last - self.since, self.value)
            self.value, self.since, self.last = value, now, now
            return moved
        self.last = now
        return None

    def frozen_s(self):
        """Seconds the latest value has been seen to hold, or None when the latest sample couldn't
        be read."""
        return None if self.value is None else self.last - self.since


def decide(age, frozen_s, recover_s, frozen_need):
    """What a main-agent call with no tool open is up for: "wait", "unreadable" (due, but the
    counter can't be read: warning only, never keys) or "go". age is its outstanding time, frozen_s
    its counter's still time at this poll's sample (Frozen.frozen_s), None when unreadable."""
    if age < recover_s:
        return "wait"
    if frozen_s is None:
        return "unreadable"
    return "go" if frozen_s >= frozen_need else "wait"


class Interrupt:
    """The events after the Escs: the interrupt is the main agent's assistant.turn_end, then an
    abort; after it, a main user.message or assistant.turn_start means the turn went on by itself (a
    queued prompt). A main user.message before the abort is a prompt queued in the stalled call
    (queued). A subagent's events never count."""

    def __init__(self):
        self.turn_end = self.aborted = self.went_on = self.queued = False

    def feed(self, event):
        if event is None or event["agent"]:
            return
        kind = event["type"]
        if not self.aborted:
            if kind == "assistant.turn_end":
                self.turn_end = True
            elif kind == "abort" and self.turn_end:
                self.aborted = True
            elif kind == "user.message":
                self.queued = True
        elif kind in ("user.message", "assistant.turn_start"):
            self.went_on = True

    def going_on(self):
        return self.went_on or self.queued


Result = collections.namedtuple("Result", "action reason keys continued")
# keys: whether the Escs were sent. reason is None only for a recovery that typed "continue".
# Action "wait" (reason "front" or "recording"): nothing typed or logged; looked at again next poll.


def run(io):
    """One recovery, from the checks just before the Escs to "continue". io gives: outstanding()
    (new events read, the stalled call still outstanding), queued() (a main user.message came during
    the stalled call, among the events read so far), session_alive(), permission_waiting(), front()
    (true when in front or unknown), recording() (a live take), input_line(), events() (the reduced
    events read since the last call), send(text), sleep(seconds) and mark() (the voice mark says
    "continue", in a tab that has one). Returns a Result, or None when the call had ended (nothing
    typed or logged)."""
    if not io.outstanding():
        return None
    if not io.session_alive():
        return Result("recover-failed", "session-gone", False, False)
    if io.permission_waiting():
        return Result("recover-failed", "permission-waiting", False, False)
    before = io.input_line()
    # The reads above take a few seconds, so the front tab, the take and the call are looked at
    # again just before the first Esc.
    if io.front():
        return Result("wait", "front", False, False)
    if io.recording():
        return Result("wait", "recording", False, False)
    if not io.outstanding():
        return None
    queued = io.queued()
    io.send(ESC)
    io.sleep(ESC_GAP_S)
    io.send(ESC)
    watch, waited = Interrupt(), 0.0
    while True:
        for event in io.events():
            watch.feed(event)
        if watch.aborted:
            break
        if waited >= INTERRUPT_WAIT_S:
            return Result("recover-failed", "no-interrupt", True, False)
        io.sleep(STEP_S)
        waited += STEP_S
    waited = 0.0
    while not watch.going_on() and waited < SETTLE_S:
        io.sleep(STEP_S)
        waited += STEP_S
        for event in io.events():
            watch.feed(event)
    if watch.going_on() or queued:
        return Result("recovered", "queued", True, False)
    if before != "empty":
        return Result("recovered", "draft" if before == "typed" else "input-unreadable", True, False)
    for reason, failed in (("front", io.front), ("recording", io.recording),
                           ("session-gone", lambda: not io.session_alive()),
                           ("permission-waiting", io.permission_waiting)):
        if failed():
            return Result("recover-failed", reason, True, False)
    after = io.input_line()
    if after != "empty":
        return Result("recover-failed", "draft" if after == "typed" else "input-unreadable", True, False)
    for event in io.events():   # the last look: a prompt that started meanwhile gets no "continue"
        watch.feed(event)
    if watch.going_on():
        return Result("recovered", "queued", True, False)
    io.mark()
    io.send("continue")
    io.sleep(RETURN_GAP_S)
    io.send("\r")
    return Result("recovered", None, True, True)


def stalled_again(recovered_at, now):
    """Rung (d): whether a new stall, now, comes within AGAIN_S of the session's last recovery."""
    return recovered_at is not None and now - recovered_at < AGAIN_S


WHY = {
    "front": "it came to the front",
    "recording": "a take started",
    "session-gone": "its session has gone",
    "permission-waiting": "a permission request is waiting",
    "draft": "its input box has text",
    "input-unreadable": "its input box couldn't be read",
    "counter-unreadable": "its screen couldn't be read",
}


def outcome_line(tab, result):
    """The line shown and spoken for a recovery's outcome (confirmation 4: every time it acts)."""
    if result.action == "recovered":
        if result.continued:
            return "%s was stuck: interrupted, and continue sent." % tab
        if result.reason == "queued":
            return "%s was stuck: interrupted, and its queued prompt is running." % tab
        if result.reason == "draft":
            return "%s was stuck: interrupted, and its draft kept." % tab
        return "%s was stuck: interrupted, but not continued: %s." % (tab, WHY[result.reason])
    if result.reason == "no-interrupt":
        return "%s is still stuck: the interrupt didn't take." % tab
    if result.keys:
        return "%s was stuck: interrupted, but not continued: %s." % (tab, WHY[result.reason])
    return "%s looks stuck, but nothing was typed: %s." % (tab, WHY[result.reason])


def again_line(tab):
    return "%s stalled again." % tab


def request_waiting(run_dir, session, now, alive=None):
    """va-send's request_waiting rule: a run/pending/<session>/*.json whose pid is above 1 and
    running and whose at is under REQUEST_KEEP_S old."""
    alive = alive or pid_alive
    for path in glob.glob(os.path.join(glob.escape(os.path.join(run_dir, "pending", session)), "*.json")):
        try:
            with open(path, encoding="utf-8") as f:
                data = json.load(f)
        except (OSError, ValueError):
            continue
        if not isinstance(data, dict):
            continue
        pid, at = data.get("pid"), data.get("at")
        if isinstance(pid, int) and not isinstance(pid, bool) and pid > 1 and isinstance(at, (int, float)) \
                and not isinstance(at, bool) and now - at < REQUEST_KEEP_S and alive(pid):
            return True
    return False


def take_live(run_dir, command_of):
    """Whether run/recording is a take under way, by the speech queue's rule (va-queue.sh's
    vq_recording, VoiceCore's RecordingMarker.isLive): its pid is a running process whose command
    names build/release/va-listen. command_of(pid) gives that `ps -o command=`, or "" for none. A
    crashed listener's marker, or one with no pid, is no take."""
    try:
        with open(os.path.join(run_dir, "recording"), encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return False
    pid = data.get("pid") if isinstance(data, dict) else None
    if not isinstance(pid, int) or isinstance(pid, bool) or pid <= 1:
        return False
    return "build/release/va-listen" in (command_of(pid) or "")


def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


RECOVERY_ACTIONS = ("recovered", "recover-failed", "stalled-again")


def report(lines):
    """--recoveries: the counts by action and reason, each recovery decision, and the near misses'
    freezes, longest first, from watchdog.log's lines."""
    records = []
    for line in lines:
        try:
            record = json.loads(line)
        except ValueError:
            continue
        if isinstance(record, dict) and record.get("action") in RECOVERY_ACTIONS + ("near-miss",):
            records.append(record)
    counts = collections.Counter((r["action"], outcome(r)) for r in records)
    out = ["counts"]
    out += ["  %-15s %-20s %d" % (action, why, n) for (action, why), n in sorted(counts.items())] or ["  none"]
    out.append("recoveries")
    found = [r for r in records if r["action"] in RECOVERY_ACTIONS]
    out += ["  %s %s  %s  call %s  frozen %s  %s bytes  rung %s  %s, %s" % (
        r.get("day", "-"), r.get("at", "-"), r.get("tab"), seconds(r.get("outstanding_s")), seconds(r.get("frozen_s")),
        r.get("bytes", "-"), r.get("rung", "-"), r["action"], outcome(r)) for r in found] or ["  none"]
    out.append("near misses, longest freeze first")
    misses = sorted((r for r in records if r["action"] == "near-miss"), key=lambda r: -(r.get("frozen_s") or 0))
    out += ["  %s  %s %s  %s  %s" % (seconds(r.get("frozen_s")), r.get("day", "-"), r.get("at", "-"), r.get("tab"),
                                    r.get("reason")) for r in misses] or ["  none"]
    return "\n".join(out)


def outcome(record):
    if record.get("continued"):
        return "continued"
    return record.get("reason") or "-"


def seconds(value):
    return "%.1f s" % value if isinstance(value, (int, float)) else "-"
