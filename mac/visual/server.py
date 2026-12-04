"""server.py <run dir> <port>: the visual summary's window (specs/archive/mac-visual-summary.md).

One page and its event stream on 127.0.0.1 only, for this Mac. Always run as /usr/bin/python3 -I
(macOS's own, 3.9): standard library only, nothing newer than 3.9. bin/va-visual-server starts and
stops it. Port 0 takes any free port (tests). Once it listens, it writes the port it got to
<run dir>/visual/server.port, and removes that file when it exits on SIGTERM or SIGINT.

GET /               index.html, beside this file, with X-Frame-Options: DENY and Content-Security-Policy:
                    frame-ancestors 'none', so no other site can frame it and trick a click on a row
GET /vendor/<file>  marked.min.js or mermaid.min.js, from vendor/ beside this file
GET /manifest.webmanifest  the web app manifest beside this file, application/manifest+json, so Chrome
                    on the phone can install the page as an app (specs/mac-visual-mobile.md, step 9)
GET /icons/<file>   icon-192.png or icon-512.png, the manifest's icons, from icons/ beside this file
                    (make_icons.py); these two and the manifest send the frame guard as GET / does
GET /health         200
GET /events         server-sent events: at once the view of the Supacode tab in front, then a new one
                    whenever the tab in front or one of its files changes, looked at every 0.25 s with
                    `supacode tab list -f`; ": ping" every 15 s. With no answer from Supacode, the
                    last view stays.
GET /events?session=<zmx session>  the same for that one session, whatever tab is in front.
GET /status         the status page's status (specs/archive/mac-status-panel.md, status.py's build_status)
                    as one JSON body: every Claude session `claude agents --json` lists (with
                    VA_AGENT=copilot, Copilot's sessions, one per tab: copilot_sessions), grouped by
                    repo, with its tab, the voice's state and the home's QUEUE.md (the home that
                    ~/.claude/home.json names, read again at each gather; no queue without it),
                    and "sidebar", the tab sidebar's rows (specs/archive/mac-tab-sidebar.md, status.py's
                    build_sidebar): the tabs running the Mac's agent, one flat list in the
                    listener's run/recent-tabs.json order (the D-pad's, most recent first), then
                    the rest in Supacode's order, from its read-only list commands, each with its
                    repo's name, whether it has a waiting summary, the listener's background count
                    from run/tab-activity.json while that is fresh and its context tokens from its
                    transcript's tail (only the usage numbers leave that read), plus "agent" and
                    "context_marks". One thread gathers it every STATUS_POLL_S; this returns the
                    latest.
GET /status-events  server-sent events of four kinds, {"page": "<name>"}, {"status": <the status>},
                    {"scroll": "up" or "down"} and {"step": "up" or "down"}: at once the page, then
                    the status, then each again when it changes (looked at every 0.1 s), and one
                    scroll or step event for each that POST /scroll or POST /page made for this
                    listener's windows since the last look, in order (a step only to the phone's, in
                    Mac mode: specs/mac-visual-mobile.md, decision 14); ": ping" every 15 s. Each open
                    stream counts as a window of its listener.
POST /page          a body of up, down, status, spoken, summary or reply: the window's next page
                    (status.py's next_page), from and to <run dir>/visual/page (summary with none);
                    answers its name and a newline, or 400 for any other body. In the phone's Mac
                    mode, with a phone window open and shown, up and down step the phone's views
                    instead (a step event on its stream), answered "phone", and the desk's page stays
                    (step_phone; specs/mac-visual-mobile.md, decision 14).
POST /scroll        a body of left or right, the D-pad press the listener asks about before it walks
                    the tabs (AO-12): on the reply page, with a window open, the reply's scroll
                    (REPLY_SCROLLS), sent to the windows as a scroll event and answered "up" or
                    "down", or "top" or "end" with nothing sent when the reply is already at that
                    edge (scroll_answer); otherwise "no", also before any edge is reported and for
                    a tab with no row (norow), and the listener walks the tabs. 400 for any other
                    body. In the phone's Mac mode (run/remote/active), with a phone window open and
                    shown, the phone's view and edge decide instead, and its scroll goes to the phone's
                    windows alone (scroll_reply; specs/mac-visual-mobile.md, decision 14).
POST /reply-edge    a body of top, end, both, neither or norow: where the window's reply is, or is
                    scrolling to, sent by the page whenever that changes; ok, or 400 for any other
                    body. Each listener keeps its own, forgotten once none of its windows is open.
POST /view          a body of sidebar, summary, reply, spoken, norow or hidden: the view a window in
                    the phone layout has swiped to, or hidden while its browser is in the background
                    (PHONE_VIEWS; decision 15); ok, or 400. Each listener keeps its own; the phone's
                    is the one POST /scroll reads in Mac mode.
POST /focus         a body of a Supacode tab ID (valid_tab, at most 64 bytes), from a tap on a sidebar
                    row (specs/mac-visual-mobile.md): the line {"tab":"<id>"} handed to the listener
                    on <run dir>/focus.sock, which goes to that tab as an L arrival does; 202 "sent",
                    503 "no listener" when nothing takes it within 1 s, 400 for any other body, and
                    403 without an Origin of the page itself (desk_origin, or on the tailnet's
                    listener tailnet_origin), so another site's form post can't switch tabs.

A view is a session's run/visual/<zmx session>.json (bin/va-visual) as its title and markdown, when
the session has that file, and "session", its zmx session, so the spoken page can find its tab in
the status ({} alone for a name that isn't a session's). It also has "reply", {title, markdown} from run/visual/<zmx
session>.reply.json, when the session has that file, and "spoken", {text, heard}, when it has a
summary's text: the one being heard while run/playing.json or run/paused.json names the session,
whatever newer one waits (heard_summary), else its newest run/waiting/<zmx session>/*.txt (heard
false), or else run/tmp/<zmx session>/last.json's text (heard true), with "playing", {started, start_s, lead_ms,
length_s}, while bin/va-speak plays that summary here (run/playing.json), for the page's word
highlight (VA-50), or in Mac mode while the phone plays it (phone_timing: no audio here, so the
length is always the estimate below). A stream's length_s is an estimate until its download is complete (estimated,
then from_s and from_share where the mark hands over to the real length; VA-93), from each engine's
speaking rate, learned from its streamed clips and kept in <run dir>/visual/speech-rate.json. A
change to any of those files sends the view again. Only requests whose Host is 127.0.0.1:<port> or localhost:<port>
are answered (403 otherwise), so a page elsewhere can't reach it through DNS rebinding; no CORS
headers are sent. The phone (specs/mac-visual-mobile.md, decision 12): with VA_VISUAL_TAILNET_PORT
(config.sh, 8443, the port the browser sees) and VA_VISUAL_TAILNET_LISTEN (8789) both set, a second
listener on 127.0.0.1:<VA_VISUAL_TAILNET_LISTEN> serves the same routes for `tailscale serve
--https=8443 http://127.0.0.1:8789` alone. The desk's listener (<port>) never answers the tailnet,
and the second one never answers a local Host, so where a request came from is the listener's, never
a header's. On the second, every request needs the Host <this Mac's tailnet name>:<VA_VISUAL_TAILNET_PORT>
(tailnet_host, the name read once at the start from `tailscale status --json` and logged) and exactly
one Tailscale-User-Login equal to the owner's login (decision 11, tailnet_caller; User[Self.UserID]'s
LoginName in the same status, tailnet_owner), which `tailscale serve` sets from the caller's identity,
having dropped any the client sent; every POST there needs the Origin https://<tailnet name>:<port>
(tailnet_origin); otherwise 403, and with no name or owner login found every request there gets 403.
The log says only whether a login was found, never which. Its /status-events streams, /reply-edge
and /view go to its own reply-scroll state, never the desk's (decision 10), so a phone left open
can't take the desk's left and right; only in Mac mode does POST /scroll read the phone's, and then
only while a phone window shows (decisions 14 and 15).
"""
import collections
import glob
import json
import os
import re
import select
import signal
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)   # -I leaves this folder off sys.path
import status  # noqa: E402

HOME_FILE = os.path.join(os.path.expanduser("~"), ".claude", "home.json")   # names the home, whose QUEUE.md is the queue
POLL_S = 0.25
STATUS_POLL_S = 2
STATUS_EVENTS_POLL_S = 0.1
PAGE_BODY_MAX = 16
FOCUS_BODY_MAX = 64          # POST /focus's tab ID: a UUID on this Mac, 36
FOCUS_TIMEOUT_S = 1
TAILNET_TIMEOUT_S = 2        # `tailscale status --json`, once at the start
# The page in no other site's frame, so its rows can't be clicked through a disguised overlay
# (clickjacking a tab switch): GET / sends both, the older header for older browsers.
FRAME_GUARD = (("X-Frame-Options", "DENY"), ("Content-Security-Policy", "frame-ancestors 'none'"))
TAB_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}\Z")
TAILNET_NAME = re.compile(r"[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+\Z")
PING_S = 15
VENDOR_FILES = ("marked.min.js", "mermaid.min.js")
ICON_FILES = ("icon-192.png", "icon-512.png")   # icons/, made by make_icons.py, named in manifest.webmanifest
PING = b": ping\n\n"
SESSION_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*\Z")


# The pure parts, tested in test_server.py.

tab_session = status.tab_session   # a Supacode tab ID's zmx session


def valid_session(name):
    """A session name that can only name a file in the visual folder."""
    return bool(name) and SESSION_NAME.match(name) is not None


def view_from_text(text):
    """What the page gets for a session from its file's text: its title and markdown, or {} when it
    has no file (None) or the file isn't a visual summary."""
    if text is None:
        return {}
    try:
        data = json.loads(text)
    except ValueError:
        return {}
    if not isinstance(data, dict):
        return {}

    def string(key):
        value = data.get(key)
        return value if isinstance(value, str) else ""

    return {"title": string("title"), "markdown": string("markdown")}


def reply_from_text(text):
    """The reply page's part of a view from a session's reply file's text (bin/va-visual writes it
    before its model call): {"title", "markdown"}, or None when there's no file (None) or it isn't
    one."""
    view = view_from_text(text)
    return view or None


def event_bytes(view):
    """One server-sent event carrying a view, as one data line."""
    return b"data: " + json.dumps(view, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n\n"


def local_host(host, port):
    """The desk listener's Hosts: this Mac's own names for the server, with its port. Nothing else
    is answered there, the tailnet's name included (specs/mac-visual-mobile.md, decision 12)."""
    return host in ("127.0.0.1:%d" % port, "localhost:%d" % port)


def desk_origin(origin, port):
    """POST /focus's Origin on the desk listener (decision 9): the page itself, on this Mac's names
    over http. A missing one, "null" or another site's is refused, so a page elsewhere can't switch
    tabs with a form post."""
    return origin in ("http://127.0.0.1:%d" % port, "http://localhost:%d" % port)


def tailnet_origin(origin, tailnet):
    """Every POST's Origin on the tailnet listener (decision 12): the page itself, at the tailnet's
    https URL ("<name>:<port>", or None: then none is)."""
    return tailnet is not None and origin == "https://" + tailnet


def tailnet_host(status_text, port):
    """The tailnet's "<name>:<port>" from `tailscale status --json`'s text: its Self.DNSName with
    the trailing dot dropped, or None with no port, no name or text that isn't a status."""
    if not port:
        return None
    try:
        name = json.loads(status_text)["Self"]["DNSName"]
    except (ValueError, KeyError, TypeError):
        return None
    if not isinstance(name, str):
        return None
    name = name.rstrip(".").lower()
    return "%s:%s" % (name, port) if TAILNET_NAME.match(name) else None


def tailnet_owner(status_text):
    """This Mac's owner's Tailscale login from `tailscale status --json`'s text (User[Self.UserID]'s
    LoginName), or None. Kept in memory only: never logged or written (decision 11)."""
    try:
        data = json.loads(status_text)
        login = data["User"][str(data["Self"]["UserID"])]["LoginName"]
    except (ValueError, KeyError, TypeError):
        return None
    return login if isinstance(login, str) and login else None


def tailnet_caller(host, logins, tailnet, owner):
    """Whether the tailnet listener answers a request (decisions 11 and 12): its Host the tailnet's
    "<name>:<port>" and exactly one Tailscale-User-Login (`logins`, every value it carries) equal to
    the owner's login, which `tailscale serve` sets from the caller's identity and strips from what
    the client sent. A local Host there, no name or owner login known, a tagged device's request (no
    header) or another user's: no. Locality never comes from a header: only the listener says it."""
    return (tailnet is not None and host == tailnet and owner is not None
            and len(logins) == 1 and logins[0] == owner)


def valid_tab(tab):
    """A Supacode tab ID, as the listener checks it (VoiceCore's validTabID)."""
    return TAB_ID.match(tab) is not None


def focus_line(tab):
    """The line POST /focus hands the listener on run/focus.sock (VoiceCore's focusTab), its newline
    included: the listener takes only ended lines."""
    return (json.dumps({"tab": tab}, separators=(",", ":")) + "\n").encode("utf-8")


def send_focus(path, tab, timeout=FOCUS_TIMEOUT_S):
    """Hands the listener the tap's line on its socket at path, then hangs up. False when nothing
    listens there (no listener, or one from before run/focus.sock) or it doesn't take the line in time."""
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(timeout)
    try:
        sock.connect(path)
        sock.sendall(focus_line(tab))
        return True
    except OSError:
        return False
    finally:
        sock.close()


# The files and Supacode.

def session_file(run_dir, session):
    return os.path.join(run_dir, "visual", session + ".json")


def file_key(path):
    """What changes when a visual summary is written (a new file moved into place), or None."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    return (st.st_mtime_ns, st.st_ino)


def read_view(path):
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        text = None
    return view_from_text(text)


def reply_file(run_dir, session):
    return os.path.join(run_dir, "visual", session + ".reply.json")


def waiting_summaries(run_dir, session):
    """The session's waiting summaries' paths (the Stop hook's run/waiting/<session>/*.txt), by name."""
    return sorted(glob.glob(os.path.join(glob.escape(os.path.join(run_dir, "waiting", session)), "*.txt")))


def last_spoken_file(run_dir, session):
    return os.path.join(run_dir, "tmp", session, "last.json")


def playing_json(run_dir):
    return os.path.join(run_dir, "playing.json")


def paused_json(run_dir):
    return os.path.join(run_dir, "paused.json")


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def playing_audio(data, session, shown, saved_dir):
    """From run/playing.json's data (bin/va-speak's playing()): (the audio file it plays, its timing
    {"started", "start_s", "lead_ms"}) when it plays the summary the spoken page shows, else None.
    shown is the waiting summary's path the page shows, or None for last.json's text. The waiting
    file must be one of those va-speak was given (--waiting); last.json's text plays only from the
    complete last.pcm or last.aiff, since a stream's .part is a new summary whose text isn't in
    last.json yet. Only audio saved here counts: Mac mode's (the phone's) has no file, and
    phone_timing reads it instead."""
    if not isinstance(data, dict) or data.get("session") != session:
        return None
    started, start_s, lead_ms = data.get("started"), data.get("start_s"), data.get("lead_ms")
    if not (number(started) and number(start_s) and number(lead_ms)):
        return None
    path, waiting = data.get("file"), data.get("waiting")
    if not isinstance(path, str) or not isinstance(waiting, list):
        return None
    names = ("last.pcm", "last.aiff") + (("last.pcm.part",) if shown is not None else ())
    real = os.path.realpath
    if real(path) not in [real(os.path.join(saved_dir, name)) for name in names]:
        return None
    if shown is None:
        if waiting:
            return None
    elif real(shown) not in [real(p) for p in waiting if isinstance(p, str)]:
        return None
    return path, {"started": started, "start_s": start_s, "lead_ms": lead_ms}


def phone_timing(data, session, shown):
    """Mac mode's counterpart of playing_audio (specs/mac-visual-mobile.md, Curtis, 2026-11-17,
    20:43): run/playing.json as va-speak writes it at the phone's started, with no audio file here
    and no lead, for the summary the spoken page shows (the same waiting-file rule). Its timing
    {"started", "start_s", "lead_ms"}, or None. Only for Mac mode (the caller checks mac_mode)."""
    if not isinstance(data, dict) or data.get("session") != session or data.get("file"):
        return None
    started, start_s, lead_ms = data.get("started"), data.get("start_s"), data.get("lead_ms")
    if not (number(started) and number(start_s) and number(lead_ms)):
        return None
    waiting = data.get("waiting")
    if not isinstance(waiting, list):
        return None
    if shown is None:
        if waiting:
            return None
    elif os.path.realpath(shown) not in [os.path.realpath(p) for p in waiting if isinstance(p, str)]:
        return None
    return {"started": started, "start_s": start_s, "lead_ms": lead_ms}


# The word highlight's estimate while a stream downloads (VA-93): the summary's characters over the
# engine's speaking rate, learned from each streamed clip once its real length is known.
SPOKEN_TOKENS = re.compile(r"\[[^\]]*\]|\s+|[^\s\[]+|\[")
DEFAULT_CPS = 15.0        # characters a second, until an engine's first clip
CPS_RANGE = (5.0, 40.0)   # a clip's rate outside this isn't speech at a normal pace, so it's left out
RATE_CLIPS = 5            # the first clips are averaged; after that each moves the rate a fifth of the way
CLIPS_KEPT = 8
MAX_DRIFT = 0.15          # the handover's share at most this far from the real length's (handover)
SHOWN_S = 2.5             # a clip's estimate not asked for longer than this wasn't on a page: no handover
HEARD_GRACE_S = 2.0       # a summary stays up this long once neither playing.json nor paused.json names it


def spoken_chars(text):
    """The characters the page spreads a clip over, as index.html's highlightSpoken: each word's and
    one space after it; audio tags ([pause]) and spaces count for nothing."""
    total = 0
    for token in SPOKEN_TOKENS.findall(text or ""):
        if token[0].isspace() or re.fullmatch(r"\[.*\]", token):
            continue
        total += len(token) + 1
    return total


def next_rate(cps, clips, sample):
    """An engine's (rate, clips counted) after one more clip's rate: the mean of its first
    RATE_CLIPS clips (so the first replaces the default), then a moving average over about as many."""
    clips = min(clips + 1, RATE_CLIPS)
    return cps + (sample - cps) / clips, clips


def rates_from_text(text):
    """The rate file's contents ({"engines": {<engine>: {"cps", "clips"}}, "last": <clip>}), or
    an empty one when there's no file or it isn't one."""
    try:
        data = json.loads(text) if text is not None else None
    except ValueError:
        data = None
    engines = data.get("engines") if isinstance(data, dict) else None
    rates = {"engines": {}, "last": data.get("last") if isinstance(data, dict) else None}
    for engine, rate in (engines.items() if isinstance(engines, dict) else []):
        if isinstance(rate, dict) and number(rate.get("cps")) and rate["cps"] > 0 and number(rate.get("clips")):
            rates["engines"][engine] = {"cps": float(rate["cps"]), "clips": int(rate["clips"])}
    return rates


def handover(timing, estimate_s, length_s, now):
    """Where the page's mark moves from the estimated length onto the real one, learned at now
    (epoch seconds): (from_s, from_share), the clip's position then and the share of the characters
    the estimate had reached there. From there the page spreads the rest of the words over the rest
    of the real length, so the mark neither jumps back nor forward. An estimate far off is held to
    within MAX_DRIFT of the real length's share, a small jump rather than a mark that races or
    stands still for the rest of the clip. None while nothing was marked yet (the lead), when the
    real length simply applies."""
    heard = now - timing["started"] - timing["lead_ms"] / 1000.0
    if heard <= 0:
        return None
    position = timing["start_s"] + heard
    real = position / length_s
    return position, min(max(position / estimate_s, real - MAX_DRIFT, 0.0), real + MAX_DRIFT, 1.0)


def current_engine():
    """The summary engine set now, as bin/va-engine current prints it, or "" when it can't say."""
    return command_output([os.path.join(HERE, "..", "bin", "va-engine"), "current"], 2).strip()


class Highlights:
    """The streamed clips' lengths for the word highlight: each clip's estimate, kept while it plays
    so the mark doesn't move under it, the point where it handed over to the real length, and each
    engine's speaking rate, learned from every streamed clip once its real length is known and kept
    in <run dir>/visual/speech-rate.json. engine() names the engine a new clip plays in. It also
    keeps each session's summary last seen playing or paused, and when (hear, recall, recent),
    since a newer turn's Stop hook removes that file while it is still being heard."""

    def __init__(self, path, engine=current_engine):
        self.path, self.engine = path, engine
        self.lock = threading.Lock()
        self.clips = {}
        self.texts = {}
        self.rates = rates_from_text(read_text(path))

    def hear(self, session, heard, now):
        """Keep a session's summary being heard (heard_summary's answer) as seen at now."""
        with self.lock:
            self.texts[session] = (heard, now)

    def recall(self, session, shown):
        """The text kept for a session's waiting file, or None."""
        with self.lock:
            kept = self.texts.get(session)
            return kept[0][1] if kept and kept[0][0] == shown else None

    def recent(self, session, now):
        """A session's summary heard within HEARD_GRACE_S of now, or None."""
        with self.lock:
            kept = self.texts.get(session)
            return kept[0] if kept and now - kept[1] <= HEARD_GRACE_S else None

    def cps(self, engine):
        with self.lock:
            rate = self.rates["engines"].get(engine)
            return rate["cps"] if rate else DEFAULT_CPS

    def estimate(self, clip, text, now):
        """A clip's estimated length in seconds, the same each time it is asked; None with no words.
        now (epoch seconds) is kept as when a page last showed it."""
        with self.lock:
            if clip in self.clips:
                self.clips[clip]["shown"] = now
                return self.clips[clip]["estimate_s"]
        chars = spoken_chars(text)
        estimate = chars / self.cps(self.engine()) if chars else None
        with self.lock:
            entry = self.clips.setdefault(clip, {"estimate_s": estimate, "real": False, "handover": None})
            entry["shown"] = now
            while len(self.clips) > CLIPS_KEPT:
                del self.clips[next(iter(self.clips))]
            return entry["estimate_s"]

    def real(self, clip, timing, now):
        """The handover point of a clip whose real length (timing's length_s) is known now
        (handover), worked out the first time it is asked; None for a clip that had no estimate
        shown, or none in the SHOWN_S before (its page was on another tab): a page drawn now starts
        from the real length, with nothing to keep in step."""
        with self.lock:
            entry = self.clips.get(clip)
            if entry is None or entry["estimate_s"] is None:
                return None
            if not entry["real"]:
                entry["real"] = True
                if now - entry["shown"] <= SHOWN_S:
                    entry["handover"] = handover(timing, entry["estimate_s"], timing["length_s"], now)
            return entry["handover"]

    def learn(self, audio, engine, chars, length_s):
        """One streamed clip's rate for its engine, once per clip (audio: its complete file's
        file_key), written to the rate file. A rate outside CPS_RANGE is left out."""
        audio = list(audio)
        with self.lock:
            if self.rates["last"] == audio:
                return
            self.rates["last"] = audio
            sample = chars / length_s
            if CPS_RANGE[0] <= sample <= CPS_RANGE[1]:
                rate = self.rates["engines"].get(engine, {"cps": DEFAULT_CPS, "clips": 0})
                cps, clips = next_rate(rate["cps"], rate["clips"], sample)
                self.rates["engines"][engine] = {"cps": round(cps, 3), "clips": clips}
            text = json.dumps(self.rates, sort_keys=True) + "\n"
            tmp = "%s.%d.tmp" % (self.path, os.getpid())
            try:
                with open(tmp, "w") as f:
                    f.write(text)
                os.replace(tmp, self.path)
            except OSError as e:
                print("%s speech rate: %s" % (time.strftime("%H:%M:%S"), e), file=sys.stderr, flush=True)


def audio_length(path):
    """A complete audio file's length in seconds, as bin/va-speak's audio_length: a .pcm's bytes at
    48000 a second (24 kHz mono s16le), an .aiff's frames over its rate; None when it can't tell.
    aifc is imported here, so a Python without it (3.13 removed it) loses only the say voice's."""
    if path.endswith(".pcm"):
        try:
            return os.path.getsize(path) / 48000.0
        except OSError:
            return None
    if not path.endswith(".aiff"):
        return None
    try:
        import aifc
    except ImportError:
        return None
    try:
        with aifc.open(path, "rb") as f:
            return f.getnframes() / float(f.getframerate())
    except (OSError, EOFError, aifc.Error, ZeroDivisionError):
        return None


def playing_view(run_dir, session, shown, text, highlights, now=None):
    """The spoken page's "playing": the timing of the summary it shows (text) while va-speak plays it
    here, {"started", "start_s", "lead_ms", "length_s"}, for the word highlight (VA-50), or None. A
    stream's length is known only once its download is complete (the .part renamed); until then
    length_s is highlights' estimate, with "estimated": true, and once it is known "from_s" and
    "from_share" say where the mark hands over (handover), and the clip's rate is learned for its
    engine (last.json's, once it holds this text). In Mac mode the phone plays it and no audio is
    saved here, so its length stays the estimate throughout (phone_timing). now is the epoch time
    (time.time())."""
    try:
        data = json.loads(read_text(playing_json(run_dir)) or "null")
    except ValueError:
        return None
    saved = os.path.join(run_dir, "tmp", session)
    audio = playing_audio(data, session, shown, saved)
    now = time.time() if now is None else now
    if audio is None:
        timing = phone_timing(data, session, shown) if mac_mode(run_dir) else None
        if timing is None:
            return None
        estimate = highlights.estimate((data.get("pid"), "phone", timing["start_s"]), text, now)
        if estimate is None:
            return None
        timing.update(length_s=estimate, estimated=True)
        return timing
    path, timing = audio
    clip = (data.get("pid"), path, timing["start_s"])
    streamed = path.endswith(".part")
    if streamed:
        if os.path.exists(path):
            estimate = highlights.estimate(clip, text, now)
            if estimate is None:
                return None
            timing.update(length_s=estimate, estimated=True)
            return timing
        path = path[:-len(".part")]
    length = audio_length(path)
    if length is None or length <= 0:
        return None
    timing["length_s"] = length
    if streamed:
        point = highlights.real(clip, timing, now)
        if point is not None:
            timing["from_s"], timing["from_share"] = point
        try:
            last = json.loads(read_text(os.path.join(saved, "last.json")) or "null")
        except ValueError:
            last = None
        audio_key = file_key(path)
        if (isinstance(last, dict) and isinstance(last.get("engine"), str) and isinstance(last.get("text"), str)
                and last["text"].strip() == text.strip() and audio_key is not None and spoken_chars(text)):
            highlights.learn(audio_key, last["engine"], spoken_chars(text), length)
    return timing


def last_spoken_text(run_dir, session):
    """run/tmp/<session>/last.json's text, or None."""
    text = read_text(last_spoken_file(run_dir, session))
    try:
        data = json.loads(text) if text is not None else None
    except ValueError:
        data = None
    spoken = data.get("text") if isinstance(data, dict) else None
    return spoken if isinstance(spoken, str) else None


def heard_summary(run_dir, session, highlights, now):
    """The summary being heard in the session, which the page shows while it plays or is paused,
    whatever newer one waits: (its waiting file, or None for last.json's, its text, heard), from
    run/playing.json, or else run/paused.json, when it names the session. A newer turn's waiting
    file waits in the queue until this one ends or is resumed, and its Stop hook removes this one's
    file meanwhile, so its text is kept (highlights) while it can be read, and with none kept it is
    last.json's (a finished download's, a replay's, Mac mode's), unless its stream still downloads.
    For HEARD_GRACE_S after neither file names the session, the one last heard stays: a B resume or
    skip removes paused.json a moment before its replay writes playing.json. None otherwise, and
    for a stream with no waiting file, whose text isn't saved until its download is done."""
    for path in (playing_json(run_dir), paused_json(run_dir)):
        try:
            data = json.loads(read_text(path) or "null")
        except ValueError:
            data = None
        if isinstance(data, dict) and data.get("session") == session:
            break
    else:
        return highlights.recent(session, now)
    waiting = data.get("waiting")
    if not isinstance(waiting, list):
        return None
    folder = os.path.realpath(os.path.join(run_dir, "waiting", session))
    files = [p for p in waiting if isinstance(p, str) and os.path.dirname(os.path.realpath(p)) == folder]
    downloading = str(data.get("file", "")).endswith(".part") and os.path.exists(data["file"])
    if not files:
        if waiting or str(data.get("file", "")).endswith(".part"):
            return None
        text = last_spoken_text(run_dir, session)
        heard = None if text is None else (None, text, True)
    else:
        shown = max(files, key=os.path.basename)
        text = read_text(shown)
        if text is None:
            text = highlights.recall(session, shown)
        if text is None and not downloading:
            text = last_spoken_text(run_dir, session)
        heard = None if text is None else (shown, text, False)
    if heard is not None:
        highlights.hear(session, heard, now)
    return heard


def spoken_view(run_dir, session, highlights, now=None):
    """The spoken page's part of a view: the summary being heard (heard_summary) while one plays or
    is paused, else the session's newest waiting summary, {"text", "heard": False}, or with none
    the last one va-speak played (run/tmp/<session>/last.json's text), {"text", "heard": True}, or
    None with neither or with a file that can't be read. Either has "playing" (playing_view) while
    va-speak plays it here."""
    now = time.time() if now is None else now
    heard = heard_summary(run_dir, session, highlights, now)
    waiting = waiting_summaries(run_dir, session)
    if heard is not None:
        shown, text, was_heard = heard
        view = {"text": text, "heard": was_heard}
    elif waiting:
        shown = waiting[-1]
        text = read_text(shown)
        view = None if text is None else {"text": text, "heard": False}
    else:
        shown, spoken = None, last_spoken_text(run_dir, session)
        view = None if spoken is None else {"text": spoken, "heard": True}
    if view is not None:
        playing = playing_view(run_dir, session, shown, view["text"], highlights, now)
        if playing is not None:
            view["playing"] = playing
    return view


def session_view(run_dir, session, highlights):
    """What /events sends for a session: its visual summary's title and markdown (none with no
    file), "session", the session itself, so the spoken page can find its tab in the status, plus
    "reply" when it has a reply file and "spoken" when it has a spoken summary's text."""
    view = read_view(session_file(run_dir, session))
    view["session"] = session
    reply = reply_from_text(read_text(reply_file(run_dir, session)))
    if reply is not None:
        view["reply"] = reply
    spoken = spoken_view(run_dir, session, highlights)
    if spoken is not None:
        view["spoken"] = spoken
    return view


def view_key(run_dir, session, highlights, now=None):
    """What changes when anything in a session's view does."""
    return (file_key(session_file(run_dir, session)), file_key(reply_file(run_dir, session)),
            json.dumps(spoken_view(run_dir, session, highlights, now), sort_keys=True))


def front_session():
    """The zmx session of the tab in front, or None when Supacode doesn't answer."""
    try:
        out = subprocess.run(["supacode", "tab", "list", "-f"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             universal_newlines=True, timeout=1)
    except (OSError, subprocess.SubprocessError):
        return None
    if out.returncode != 0:
        return None
    return tab_session(out.stdout)


def write_port_file(path, port):
    tmp = "%s.%d.tmp" % (path, os.getpid())
    with open(tmp, "w") as f:
        f.write("%d\n" % port)
    os.replace(tmp, path)


# The status page's inputs, and the window's page.

def command_output(args, timeout):
    """A command's output, or "" when it fails or takes longer than timeout seconds."""
    try:
        out = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             universal_newlines=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError):
        return ""
    return out.stdout if out.returncode == 0 else ""


def read_text(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (OSError, UnicodeDecodeError):
        return None


def activity_file(run_dir):
    return os.path.join(run_dir, "tab-activity.json")


def read_activity(run_dir):
    """The listener's run/tab-activity.json, parsed, or None when it is missing or isn't JSON
    (status.activity_counts decides whether it is fresh)."""
    try:
        return json.loads(read_text(activity_file(run_dir)) or "null")
    except ValueError:
        return None


def read_recent_tabs(run_dir):
    """The listener's run/recent-tabs.json, the tabs in the D-pad's order, most recent first
    (status.parse_recent_tabs; none when it is missing or unreadable)."""
    return status.parse_recent_tabs(read_text(os.path.join(run_dir, "recent-tabs.json")))


def supacode_layout():
    """(repo IDs, worktree IDs, {worktree ID: its tab IDs}), in Supacode's order, from its three
    read-only list commands, each limited to 2 s. A failed command counts as no output, so the
    sidebar is empty rather than wrong."""
    repos = status.parse_ids(command_output(["supacode", "repo", "list"], 2))
    worktrees = status.parse_ids(command_output(["supacode", "worktree", "list", "--not-archived"], 2))
    tabs = {w: status.parse_ids(command_output(["supacode", "tab", "list", "-w", w], 2)) for w in worktrees}
    return repos, worktrees, tabs


# The tabs' context tokens (specs/archive/mac-tab-sidebar.md, step 2). Transcripts hold private message text:
# only the usage numbers leave a read (status.claude_context), and a failed read logs only the
# file's kind and the error's class, never its message or the path.
AGENT = "copilot" if os.environ.get("VA_AGENT") == "copilot" else "claude"   # bin/va-visual-server passes it
CONTEXT_MARKS = status.context_marks(os.environ.get("VA_VISUAL_CONTEXT_MARKS"))   # VA_CONTEXT_WARN's sizes
HOME = os.path.expanduser("~")
CLAUDE_PROJECTS = os.environ.get("VA_CLAUDE_PROJECTS") or os.path.join(HOME, ".claude", "projects")   # tests set their own
COPILOT_STATE = os.environ.get("VA_COPILOT_STATE") or os.path.join(HOME, ".copilot", "session-state")
TAIL_BYTES = 256 * 1024
SESSION_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]*\Z")


def transcript_path(root, entry):
    """A Claude Code session's transcript, root/<project_folder(cwd)>/<sessionId>.jsonl, from its
    `claude agents --json` entry, or None without a cwd or a sessionId that can only name a file."""
    sid, cwd = entry.get("sessionId"), entry.get("cwd")
    if not isinstance(sid, str) or not SESSION_ID.match(sid) or not isinstance(cwd, str) or not cwd:
        return None
    return os.path.join(root, status.project_folder(cwd), sid + ".jsonl")


def tail_value(path, size, parse):
    """parse's answer for the file's last TAIL_BYTES, and further back, doubling up to the whole
    file, while it answers None. A tail that starts mid-file drops its cut first line."""
    with open(path, "rb") as f:
        length = TAIL_BYTES
        while True:
            start = max(0, size - length)
            f.seek(start)
            data = f.read(size - start)
            if start > 0:
                data = data[data.find(b"\n") + 1:] if b"\n" in data else b""
            found = parse(data.decode("utf-8", "replace"))
            if found is not None or start == 0:
                return found
            length *= 2


class TailCache:
    """Each file's parse answer, kept by its path, size and modification time, so an unchanged file
    isn't read again. kind names the files in the log (transcript). Every error of a read is caught
    here and logged by its class alone, once for each version of the file; a missing file is no
    answer and logs nothing."""

    def __init__(self, parse, kind):
        self.parse, self.kind = parse, kind
        self.lock = threading.Lock()
        self.kept = {}

    def value(self, path):
        try:
            st = os.stat(path)
        except FileNotFoundError:
            return None
        except Exception as e:   # noqa: BLE001 — never the message: it can name the file
            self.log(e)
            return None
        key = (st.st_size, st.st_mtime_ns)
        with self.lock:
            kept = self.kept.get(path)
        if kept is not None and kept[0] == key:
            return kept[1]
        try:
            found = tail_value(path, st.st_size, self.parse)
        except Exception as e:   # noqa: BLE001
            self.log(e)
            found = None
        with self.lock:
            self.kept[path] = (key, found)
        return found

    def keep_only(self, paths):
        """Forget the files not in paths (tabs closed since)."""
        with self.lock:
            self.kept = {p: v for p, v in self.kept.items() if p in paths}

    def log(self, error):
        print("%s context: %s %s" % (time.strftime("%H:%M:%S"), self.kind, type(error).__name__),
              file=sys.stderr, flush=True)


def tab_contexts(sessions, cache, path_of):
    """{zmx session: context} for each tab's session, from its file's tail (path_of(entry): a
    transcript, or Copilot's events.jsonl) through cache; a tab with no file or no usage record has
    none."""
    paths = {tab: path_of(entry) for tab, entry in sessions.items()}
    paths = {tab: path for tab, path in paths.items() if path}
    cache.keep_only(set(paths.values()))
    found = {tab: cache.value(path) for tab, path in paths.items()}
    return {tab: value for tab, value in found.items() if value is not None}


def claude_transcript(entry):
    return transcript_path(CLAUDE_PROJECTS, entry)


def event_log_path(root, entry):
    """A Copilot session's root/<sessionId>/events.jsonl, or None for a sessionId that can't only
    name a folder."""
    sid = entry.get("sessionId")
    if not isinstance(sid, str) or not SESSION_ID.match(sid):
        return None
    return os.path.join(root, sid, "events.jsonl")


def copilot_event_log(entry):
    return event_log_path(COPILOT_STATE, entry)


def copilot_locks(root):
    """[(pid, sessionId)] for each inuse.<pid>.lock under root's session folders, or None when root
    can't be read (then the status says it can't list sessions). In the folders' own listing order,
    not sorted, as the listener's copilotLocks reads them (FileManager's order, the same as
    os.listdir's on APFS), so a tie between two sessions in one tab goes the same way in both."""
    try:
        ids = os.listdir(root)
    except OSError:
        return None
    locks = []
    for sid in ids:
        if not SESSION_ID.match(sid):
            continue
        try:
            names = os.listdir(os.path.join(root, sid))
        except OSError:
            continue
        locks += [(pid, sid) for pid in map(status.copilot_lock_pid, names) if pid is not None]
    return locks


def copilot_statuses(run_dir):
    """The Copilot hooks' status files, run/copilot-sessions/<pid>.json, parsed (status.parse_copilot_status),
    in the folder's listing order, as the listener's sessionFiles(in:) reads them (copilot_locks)."""
    folder = os.path.join(run_dir, "copilot-sessions")
    try:
        names = os.listdir(folder)
    except OSError:
        return []
    found = []
    for name in names:
        if not name.endswith(".json"):
            continue
        parsed = status.parse_copilot_status(read_text(os.path.join(folder, name)))
        if parsed is not None:
            found.append(parsed)
    return found


def copilot_workspaces(root, sids):
    """{sessionId: (name, cwd)} from each session's workspace.yaml, its name: and cwd: lines alone
    (status.yaml_value). A failed read gives neither and logs only its class."""
    found = {}
    for sid in sids:
        if not SESSION_ID.match(sid):
            continue
        try:
            text = read_text(os.path.join(root, sid, "workspace.yaml"))
            found[sid] = (status.yaml_value(text, "name"), status.yaml_value(text, "cwd"))
        except Exception as e:   # noqa: BLE001 — never the message
            print("%s copilot: workspace %s" % (time.strftime("%H:%M:%S"), type(e).__name__), file=sys.stderr, flush=True)
    return found


def copilot_sessions(run_dir, zmx_pids, parents, root=None):
    """Copilot's live sessions as the listener finds them: (the winner per tab, {zmx session: entry}),
    or (None, {}) when the session-state folder can't be read. Sessions with no tab, such as the
    hooks' own copilot -p calls, and those that lose their tab to one nearer its zmx pid, are left
    out (status.copilot_entries, status.tab_sessions)."""
    root = root or COPILOT_STATE
    locks = copilot_locks(root)
    if locks is None:
        return None, {}
    statuses = copilot_statuses(run_dir)
    live = {sid for pid, sid in locks if pid in parents} | {s["sessionId"] for pid, s in statuses if pid in parents}
    entries = status.copilot_entries(locks, statuses, copilot_workspaces(root, sorted(live)), parents)
    winners = status.tab_sessions(entries, zmx_pids, parents)
    return list(winners.values()), winners


def current_status(run_dir, home_file, contexts=None):
    """The status, gathered now: the Mac's agent's sessions, each linked to its tab through `zmx
    list` and `ps` (Claude Code's from `claude agents --json`; with VA_AGENT=copilot, Copilot's as the
    listener finds them, copilot_sessions, one per tab), the tab in front, the tabs with a waiting
    summary, the voice switch and the queue file, QUEUE.md in the home that home_file names, and the
    sidebar's rows (status.build_sidebar), from Supacode's layout, each tab's session, its context
    (contexts, a TailCache of status.claude_context or status.copilot_context), the listener's
    background counts and its recent tabs (run/recent-tabs.json), which order the rows. The sidebar is None, not known, when an input it needs failed
    (status.sidebar_inputs_ok), so the page then marks no tab as having no row. The status also
    carries the agent and the context marks, for the page."""
    zmx_pids = status.parse_zmx_list(command_output(["zmx", "list"], 2))
    parents = status.parse_ps(command_output(["ps", "-axo", "pid=,ppid="], 2))
    if AGENT == "copilot":
        agents, sessions = copilot_sessions(run_dir, zmx_pids, parents)
        tabs = {entry["sessionId"]: tab for tab, entry in sessions.items()}
        path_of = copilot_event_log
    else:
        agents = status.parse_agents(command_output(["claude", "agents", "--json"], 5))
        tabs = {entry.get("sessionId"): status.tab_of(entry.get("pid"), zmx_pids, parents) for entry in agents or []}
        sessions = status.tab_sessions(agents, zmx_pids, parents)
        path_of = claude_transcript
    waiting = {os.path.basename(os.path.dirname(path))
               for path in glob.glob(os.path.join(glob.escape(run_dir), "waiting", "*", "*.txt"))}
    voice_on = os.path.exists(os.path.join(run_dir, "voice-on"))
    queue_path = status.queue_path(read_text(home_file))
    queue = status.parse_queue(read_text(queue_path)) if queue_path else None
    value = status.build_status(agents, tabs, front_session(), waiting, voice_on, queue)
    value["sidebar"] = None
    layout = supacode_layout()
    if status.sidebar_inputs_ok(agents, zmx_pids, parents, *layout[:2]):
        found = tab_contexts(sessions, contexts, path_of) if contexts is not None else {}
        value["sidebar"] = status.build_sidebar(*layout, sessions, read_activity(run_dir), time.time(), found,
                                                read_recent_tabs(run_dir), waiting)
    value["agent"], value["context_marks"] = AGENT, CONTEXT_MARKS
    return value


def page_file(run_dir):
    return os.path.join(run_dir, "visual", "page")


def read_page(run_dir):
    """The window's page: <run dir>/visual/page's, or summary with none or an unknown one."""
    page = (read_text(page_file(run_dir)) or "").strip()
    return page if page in status.PAGES else "summary"


PAGE_LOCK = threading.Lock()


def step_page(run_dir, step):
    """The page after a step, written to <run dir>/visual/page, or None for an unknown step."""
    with PAGE_LOCK:
        page = status.next_page(read_page(run_dir), step)
        if page is None:
            return None
        path = page_file(run_dir)
        tmp = "%s.%d.%d.tmp" % (path, os.getpid(), threading.get_ident())
        with open(tmp, "w") as f:
            f.write(page + "\n")
        os.replace(tmp, path)
        return page


# On the reply page, the D-pad's left and right presses scroll the reply a few lines instead of
# walking the tabs (AO-12): the listener asks POST /scroll first. Right scrolls up (toward the
# reply's start) and left scrolls down; to swap them, swap the two values. Up and down stay the page
# switch on every page.
REPLY_SCROLLS = {"right": "up", "left": "down"}
# The reply's edges as the page reports them (POST /reply-edge): at its top, at its end, both (it
# doesn't scroll, or is hidden behind another page) or neither, or norow, hidden because the view's
# tab has no sidebar row ("Not a Claude Code tab"), where left and right walk the tabs. The page
# reports where a scroll is going as soon as it starts, so the press after the one that reaches an
# edge finds it.
REPLY_EDGES = ("top", "end", "both", "neither", "norow")
# The scrolls each stream can still collect, far more than a look's 0.1 s can see pressed.
REPLY_SCROLLS_KEPT = 32
# A phone-layout window's views (POST /view, specs/mac-visual-mobile.md, decision 15): the one it
# has swiped to, norow for "Not a Claude Code tab" in place of the pages, or hidden while its browser
# is in the background, so a phone left open never takes the D-pad's left and right.
PHONE_VIEWS = ("sidebar", "summary", "reply", "spoken", "norow", "hidden")


def mac_mode(run_dir):
    """Whether the phone's Mac mode is on: the bridge's run/remote/active, as the listener reads it."""
    return os.path.exists(os.path.join(run_dir, "remote", "active"))


def scroll_reply(desk, phone, page, press, mac):
    """POST /scroll's answer and where its scroll goes (decision 14): in Mac mode (mac) with a phone
    window open and shown (phone.shown()), the phone's reply view takes it, from the phone's own view
    and edge, its scroll event sent to the phone's windows alone; any other view of the phone's walks
    the tabs. Otherwise the desk's windows, on the window's page (page), as before."""
    view = phone.shown() if mac and phone is not None else None
    if view is not None:
        return phone.press(view, press)
    return desk.press(page, press)


def step_phone(phone, step, mac):
    """POST /page's up or down in Mac mode (decision 14, Curtis's answer (a), 2026-11-17, 18:58):
    with a phone window open and shown, a step event for the phone's views, and True, leaving the
    desk's page as it is; otherwise False, and the desk's page steps as before. A page's name always
    sets the desk's."""
    if not mac or phone is None or step not in ("up", "down") or phone.shown() is None:
        return False
    return phone.step(step)


def scroll_answer(page, press, edge):
    """POST /scroll's answer for a press: its scroll, "up" or "down", on the reply page; the edge
    it would scroll past, "top" or "end", when the reply is already there (a reply too short to
    scroll is at both); None, to walk the tabs, on any other page, for any other press, with no
    edge reported yet (a window still on an older page sends none and can't scroll), or while the
    reply page shows no reply for a tab with no row (norow)."""
    scroll = REPLY_SCROLLS.get(press)
    if page != "reply" or scroll is None or edge not in REPLY_EDGES or edge == "norow":
        return None
    stop = "top" if scroll == "up" else "end"
    return stop if edge in (stop, "both") else scroll


class ReplyScroll:
    """The scrolls asked of the reply page's windows, and the reply's edge as a window last reported
    it. Each /status-events stream counts as a window; with none open, a press walks the tabs and the
    edge is forgotten. Every open window gets each scroll on its status stream."""

    def __init__(self):
        self.lock = threading.Lock()
        self.windows = 0
        self.edge = None
        self.view = None   # a phone-layout window's view (see), the phone's in Mac mode (decision 15)
        self.seq = 0
        self.recent = collections.deque(maxlen=REPLY_SCROLLS_KEPT)   # (seq, scroll)

    def opened(self):
        """A window's stream opened: the scroll count it starts from, so it gets only new scrolls.
        Each listener has its own (specs/mac-visual-mobile.md, decisions 10 and 15), so a phone
        window counts only in the phone's."""
        with self.lock:
            self.windows += 1
            return self.seq

    def closed(self):
        with self.lock:
            self.windows = max(self.windows - 1, 0)
            if self.windows == 0:
                self.edge = self.view = None

    def see(self, view):
        """A phone-layout window's view (POST /view, decision 15); False for anything that isn't one."""
        if view not in PHONE_VIEWS:
            return False
        with self.lock:
            self.view = view
        return True

    def shown(self):
        """The view a window last reported, while one is open and it isn't hidden, or None."""
        with self.lock:
            return self.view if self.windows > 0 and self.view not in (None, "hidden") else None

    def report(self, edge):
        """A window's edge; False for anything that isn't one."""
        if edge not in REPLY_EDGES:
            return False
        with self.lock:
            self.edge = edge
        return True

    def press(self, page, press):
        """A left or right press's answer (scroll_answer), with a scroll sent to the windows, or None
        to walk the tabs: on any page but reply, with no window open, or for another press."""
        with self.lock:
            answer = scroll_answer(page, press, self.edge) if self.windows > 0 else None
            if answer in ("up", "down"):
                self.seq += 1
                self.recent.append((self.seq, "scroll", answer))
            return answer

    def step(self, step):
        """A D-pad up or down for a phone-layout window (decision 14, Curtis's answer (a)): sent to
        the windows as a step event, which moves the view one place; False with no window open."""
        with self.lock:
            if self.windows == 0 or step not in ("up", "down"):
                return False
            self.seq += 1
            self.recent.append((self.seq, "step", step))
            return True

    def since(self, seq):
        """(the event count now, the scrolls made since seq, oldest first)."""
        with self.lock:
            return self.seq, [value for n, kind, value in self.recent if n > seq and kind == "scroll"]

    def events(self, seq):
        """(the event count now, every event since seq, oldest first, each {"scroll": …} or {"step": …})."""
        with self.lock:
            return self.seq, [{kind: value} for n, kind, value in self.recent if n > seq]


def client_gone(sock):
    """Whether a stream's client hung up: its socket reads as closed. A stream may write nothing for
    15 s, so a closed window would otherwise count as open until its next write."""
    try:
        readable = select.select([sock], [], [], 0)[0]
        return bool(readable) and sock.recv(1, socket.MSG_PEEK) == b""
    except OSError:
        return True


class StatusBoard:
    """The latest status, shared by every stream and /status, gathered by one thread every
    STATUS_POLL_S, so a slow command never delays a page event and two windows don't double the
    commands."""

    def __init__(self, run_dir, home_file):
        self.run_dir, self.home_file = run_dir, home_file
        self.lock = threading.Lock()
        self.value = self.text = None
        self.contexts = (TailCache(status.copilot_context, "event log") if AGENT == "copilot"
                         else TailCache(status.claude_context, "transcript"))

    def gather(self):
        value = current_status(self.run_dir, self.home_file, self.contexts)
        text = json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
        with self.lock:
            self.value, self.text = value, text

    def safe_gather(self):
        """gather, with any error logged by its class alone: the status reads private files
        (transcripts, event logs, workspace names), so no message or traceback reaches the log."""
        try:
            self.gather()
        except Exception as e:   # keep the last status
            print("%s status: %s" % (time.strftime("%H:%M:%S"), type(e).__name__), file=sys.stderr, flush=True)

    def latest(self):
        """(status, its JSON text): the latest, or one gathered at once before the first ({} when
        that fails)."""
        with self.lock:
            if self.value is not None:
                return self.value, self.text
        self.safe_gather()
        with self.lock:
            if self.value is None:
                self.value, self.text = {}, "{}"
            return self.value, self.text

    def run(self):
        while True:
            self.safe_gather()   # the thread goes on
            time.sleep(STATUS_POLL_S)


class Handler(BaseHTTPRequestHandler):
    server_version = "va-visual"

    def allowed(self):
        """Whether the request may be answered, by its listener (decision 12): on the desk's, a local
        Host (local_host); on the tailnet's, the tailnet Host and the owner's login (tailnet_caller).
        Answers 403 when not."""
        host = self.headers.get("Host", "")
        if self.server.tailnet_side:
            logins = self.headers.get_all("Tailscale-User-Login") or []
            ok = tailnet_caller(host, logins, self.server.tailnet, self.server.owner)
        else:
            ok = local_host(host, self.server.server_address[1])
        if not ok:
            self.reply(403, b"forbidden\n", "text/plain; charset=utf-8")
        return ok

    def do_GET(self):
        if not self.allowed():
            return
        url = urlsplit(self.path)
        name = url.path[len("/vendor/"):] if url.path.startswith("/vendor/") else None
        icon = url.path[len("/icons/"):] if url.path.startswith("/icons/") else None
        if url.path == "/":
            self.send_file(os.path.join(HERE, "index.html"), "text/html; charset=utf-8", FRAME_GUARD)
        elif url.path == "/health":
            self.reply(200, b"ok\n", "text/plain; charset=utf-8")
        elif name in VENDOR_FILES:
            self.send_file(os.path.join(HERE, "vendor", name), "text/javascript; charset=utf-8")
        elif url.path == "/manifest.webmanifest":
            # The page as an installed app (specs/mac-visual-mobile.md, step 9), behind the same guards.
            self.send_file(os.path.join(HERE, "manifest.webmanifest"), "application/manifest+json", FRAME_GUARD)
        elif icon in ICON_FILES:
            self.send_file(os.path.join(HERE, "icons", icon), "image/png", FRAME_GUARD)
        elif url.path == "/events":
            self.events(parse_qs(url.query).get("session", [None])[0])
        elif url.path == "/status":
            self.reply(200, self.server.board.latest()[1].encode("utf-8"), "application/json; charset=utf-8")
        elif url.path == "/status-events":
            self.status_events()
        else:
            self.reply(404, b"not found\n", "text/plain; charset=utf-8")

    def do_POST(self):
        if not self.allowed():
            return
        path = urlsplit(self.path).path
        if path not in ("/page", "/scroll", "/reply-edge", "/focus", "/view"):
            self.reply(404, b"not found\n", "text/plain; charset=utf-8")
            return
        # The Origin: on the tailnet's listener every POST needs the tailnet page's (decision 12), so
        # no other site in the phone's browser can post; on the desk's, /focus needs the desk page's
        # (decision 9), and the listener's own curl calls to the rest send none.
        origin = self.headers.get("Origin")
        if self.server.tailnet_side:
            refused = not tailnet_origin(origin, self.server.tailnet)
        else:
            refused = path == "/focus" and not desk_origin(origin, self.server.server_address[1])
        if refused:
            self.reply(403, b"forbidden\n", "text/plain; charset=utf-8")
            return
        bad = {"/page": b"bad page\n", "/scroll": b"bad press\n", "/focus": b"bad tab\n"}.get(path, b"bad edge\n")
        length = self.headers.get("Content-Length", "")
        if not length.isdigit() or int(length) > (FOCUS_BODY_MAX if path == "/focus" else PAGE_BODY_MAX):
            self.reply(400, bad, "text/plain; charset=utf-8")
            return
        body = self.rfile.read(int(length)).decode("utf-8", "replace").strip()
        if path == "/focus":
            # A tap on a sidebar row (specs/mac-visual-mobile.md): the listener goes to the tab.
            if not valid_tab(body):
                self.reply(400, bad, "text/plain; charset=utf-8")
            elif send_focus(os.path.join(self.server.run_dir, "focus.sock"), body):
                self.reply(202, b"sent\n", "text/plain; charset=utf-8")
            else:
                self.reply(503, b"no listener\n", "text/plain; charset=utf-8")
            return
        if path == "/scroll":
            if body not in REPLY_SCROLLS:
                self.reply(400, bad, "text/plain; charset=utf-8")
                return
            run_dir = self.server.run_dir
            scroll = scroll_reply(self.server.scrolls, self.server.phone_scrolls, read_page(run_dir), body,
                                  mac_mode(run_dir))
            self.reply(200, ((scroll or "no") + "\n").encode("utf-8"), "text/plain; charset=utf-8")
            return
        if path == "/view":
            if self.server.scrolls.see(body):
                self.reply(200, b"ok\n", "text/plain; charset=utf-8")
            else:
                self.reply(400, b"bad view\n", "text/plain; charset=utf-8")
            return
        if path == "/reply-edge":
            # Kept by this listener's own ReplyScroll: a phone window's never reaches the desk's (decision 10).
            if self.server.scrolls.report(body):
                self.reply(200, b"ok\n", "text/plain; charset=utf-8")
            else:
                self.reply(400, bad, "text/plain; charset=utf-8")
            return
        if step_phone(self.server.phone_scrolls, body, mac_mode(self.server.run_dir)):
            self.reply(200, b"phone\n", "text/plain; charset=utf-8")
            return
        page = step_page(self.server.run_dir, body)
        if page is None:
            self.reply(400, b"bad page\n", "text/plain; charset=utf-8")
            return
        self.reply(200, (page + "\n").encode("utf-8"), "text/plain; charset=utf-8")

    def reply(self, code, body, content_type, headers=()):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def send_file(self, path, content_type, headers=()):
        try:
            with open(path, "rb") as f:
                body = f.read()
        except OSError:
            self.reply(404, b"not found\n", "text/plain; charset=utf-8")
            return
        self.reply(200, body, content_type, headers)

    def events(self, pinned):
        """The stream: the pinned session's view, or the tab in front's, sent again on each change."""
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        run_dir, highlights = self.server.run_dir, self.server.highlights
        session, sent, last_write = pinned, object(), time.monotonic()
        try:
            while True:
                if pinned is None:
                    front = front_session()
                    if front is not None:
                        session = front
                ok = valid_session(session)
                key = (session, view_key(run_dir, session, highlights) if ok else None)
                if key != sent:
                    self.wfile.write(event_bytes(session_view(run_dir, session, highlights) if ok else {}))
                    sent, last_write = key, time.monotonic()
                elif time.monotonic() - last_write >= PING_S:
                    self.wfile.write(PING)
                    last_write = time.monotonic()
                time.sleep(POLL_S)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def status_events(self):
        """The status page's stream: the page, then the status, each sent again when it changes, and
        each scroll asked of the reply since the last look ({"scroll": "up" or "down"})."""
        run_dir, board, scrolls = self.server.run_dir, self.server.board, self.server.scrolls
        seq = scrolls.opened()   # this listener's own: a phone window counts only in the phone's (decision 10)
        sent_page = sent_status = None
        last_write = time.monotonic()
        try:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            while not client_gone(self.connection):
                page = read_page(run_dir)
                if page != sent_page:
                    self.wfile.write(event_bytes({"page": page}))
                    sent_page, last_write = page, time.monotonic()
                seq, new = scrolls.events(seq)
                for event in new:   # {"scroll": …}, or a phone-layout window's {"step": …} (decision 14)
                    self.wfile.write(event_bytes(event))
                    last_write = time.monotonic()
                value, text = board.latest()
                if text != sent_status:
                    self.wfile.write(event_bytes({"status": value}))
                    sent_status, last_write = text, time.monotonic()
                if time.monotonic() - last_write >= PING_S:
                    self.wfile.write(PING)
                    last_write = time.monotonic()
                self.wfile.flush()
                time.sleep(STATUS_EVENTS_POLL_S)
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            scrolls.closed()


def main(argv):
    if len(argv) != 3 or not argv[2].isdigit():
        print("usage: server.py <run dir> <port>", file=sys.stderr)
        return 64
    run_dir, port = argv[1], int(argv[2])
    visual_dir = os.path.join(run_dir, "visual")
    os.makedirs(visual_dir, exist_ok=True)
    try:
        httpd = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    except OSError as e:
        print("server.py: can't listen on 127.0.0.1:%d: %s" % (port, e), file=sys.stderr)
        return 1
    httpd.run_dir = run_dir
    httpd.board = StatusBoard(run_dir, HOME_FILE)
    httpd.scrolls = ReplyScroll()
    httpd.highlights = Highlights(os.path.join(visual_dir, "speech-rate.json"))
    httpd.tailnet_side, httpd.tailnet, httpd.owner, httpd.phone_scrolls = False, None, None, None
    # The phone's listener (decisions 8, 11 and 12): with VA_VISUAL_TAILNET_PORT (the port the browser
    # sees, `tailscale serve --https=<port>`) and VA_VISUAL_TAILNET_LISTEN (the 127.0.0.1 port serve
    # proxies to) both set, a second listener on that port answers only the tailnet name with the
    # owner's login, both read once from `tailscale status --json`. Either empty: no second listener.
    tailnet_port = os.environ.get("VA_VISUAL_TAILNET_PORT", "")
    tailnet_listen = os.environ.get("VA_VISUAL_TAILNET_LISTEN", "")
    phone = None
    if tailnet_port.isdigit() and tailnet_listen.isdigit():
        tailnet_status = command_output(["tailscale", "status", "--json"], TAILNET_TIMEOUT_S)
        try:
            phone = ThreadingHTTPServer(("127.0.0.1", int(tailnet_listen)), Handler)
        except OSError as e:
            print("%s tailnet: can't listen on 127.0.0.1:%s: %s; the desk's listener alone" %
                  (time.strftime("%H:%M:%S"), tailnet_listen, e), flush=True)
        if phone is not None:
            # The status and highlights shared; the reply scroll its own (decisions 10 and 15), which
            # the desk's POST /scroll reads in Mac mode (decision 14).
            phone.run_dir, phone.board, phone.highlights = run_dir, httpd.board, httpd.highlights
            phone.scrolls, phone.phone_scrolls = ReplyScroll(), None
            httpd.phone_scrolls = phone.scrolls
            phone.tailnet_side = True
            phone.tailnet = tailnet_host(tailnet_status, tailnet_port)
            phone.owner = tailnet_owner(tailnet_status)   # decision 11: only whether one was found is logged
            if phone.tailnet is None:
                said = "no tailnet name found: every request refused"
            elif phone.owner is None:
                said = "%s, no owner login found: every request refused" % phone.tailnet
            else:
                said = "%s, owner login found" % phone.tailnet
            print("%s tailnet: listening on 127.0.0.1:%d for %s" % (time.strftime("%H:%M:%S"), phone.server_address[1], said),
                  flush=True)
            threading.Thread(target=phone.serve_forever, name="tailnet", daemon=True).start()
    else:
        print("%s tailnet: none" % time.strftime("%H:%M:%S"), flush=True)
    threading.Thread(target=httpd.board.run, name="status", daemon=True).start()
    port_file = os.path.join(visual_dir, "server.port")

    def stop(signum, frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        write_port_file(port_file, httpd.server_address[1])
        print("%s listening on 127.0.0.1:%d for %s" % (time.strftime("%H:%M:%S"), httpd.server_address[1], run_dir),
              flush=True)
        httpd.serve_forever()
    finally:
        try:
            os.remove(port_file)
        except OSError:
            pass
        httpd.server_close()
        if phone is not None:
            phone.server_close()
        print("%s stopped" % time.strftime("%H:%M:%S"), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
