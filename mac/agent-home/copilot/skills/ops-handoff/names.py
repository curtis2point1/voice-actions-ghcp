"""ops-handoff's checks before the launch, in one call: Launch It's Supacode test, the prompt file's
path, the new session's name, unused among the live Copilot sessions and the home queue's Owners,
and the queue rows to move.

    /usr/bin/python3 -I names.py [--continue] [--name <given name>] [--short <short name>] [--row <ID>]...

--continue looks up this session's own name, for continuing the current work. The name to start
from is --name (a name given in the invocation), else the own name with its counter bumped, else
--short (a short name for the work). Only a trailing space and integer is the counter: "handoff 2"
becomes "handoff 3", "handoff" becomes "handoff 2". The name keeps letters, digits, spaces and
hyphens only. While it is taken, the counter is bumped again.

Taken names: each live session's name, and every Owner cell in the home's QUEUE.md. A session is
live when ~/.copilot/session-state/<id>/ ($COPILOT_HOME's when set) holds an inuse.<pid>.lock whose
pid is running; its name counts only with user_named: true. Its own session is the newest live one
(by created_at) whose lock pid is an ancestor of this process and that has no created_by_session_id
(a child made by create_session holds its parent's lock too). Of a session folder it reads the lock
file names and the top-level name:, user_named:, created_by_session_id: and created_at: of
workspace.yaml, nothing else; of its own session's copilot process, only the --agent value. The home is the one home field of
../ops-coordinator/personal-home.json: an absolute, normalized path, no symlink, its own git root.

Prints one JSON object: supacode (true when $SUPACODE_SOCKET_PATH and $SUPACODE_WORKTREE_ID are set
and supacode is on PATH, else false with supacode_missing), name, prompt_file
($TMPDIR/ops-handoff-<yyyymmdd-hhmmss>.md, not yet there), own (null unless --continue finds a chosen
name), session_id (this session's own folder name, with or without --continue; null, with
session_id_error saying why, when no live folder holds its lock), agent (the --agent value on this
session's copilot process, its lock's pid, before any prompt flag, or null; only that value is read
from its command line), recap_session_id (session_id when agent is ops-coordinator, else null: what
ops-talk's context file names), with --continue close (the shell line that starts this folder's close-old-tab.sh for this
tab under nohup in a session of its own, with this session's copilot pid (its lock's),
$SUPACODE_TAB_ID, $SUPACODE_WORKTREE_ID and own, each shell-quoted, its output in prompt_file's -close.log; null when any is missing, with
close_error saying why), home (null when it can't be verified, with
home_error saying why), with a verified home queue
(QUEUE.md's path) and rows (each row to move, {line, section, text}: an In Progress or Blocked row
whose Owner is own, and each --row ID's row outside Done and Canceled; rows_closed lists the IDs
found only there, rows_absent those not found), and taken. Exits
64 on bad usage or when no name can be formed.
"""

import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

COUNTER = re.compile(r"(.*\S) (\d+)")


def clean(name):
    kept = re.sub(r"[^\w -]|_", "", name or "")
    return " ".join(kept.split())


def bump(name):
    m = COUNTER.fullmatch(name)
    return f"{m.group(1)} {int(m.group(2)) + 1}" if m else f"{name} 2"


def unquote(value):
    if len(value) >= 2 and value[0] == value[-1] == "'":
        return value[1:-1].replace("''", "'")
    if len(value) >= 2 and value[0] == value[-1] == '"':
        return value[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    return value


def workspace_fields(path):
    """(name, user_named, created_by_session_id, created_at) from workspace.yaml's top-level name:,
    user_named:, created_by_session_id: and created_at: lines only."""
    name, user_named, created_by, created_at, block = None, False, None, "", None
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.rstrip("\n")
                if block is not None:
                    if line[:1] in (" ", "\t"):
                        block.append(line.strip())
                        continue
                    name, block = " ".join(p for p in block if p), None
                if line.startswith("name:"):
                    value = line[5:].strip()
                    if value[:1] in ("|", ">"):
                        block = []
                    else:
                        name = unquote(value)
                elif line.startswith("user_named:"):
                    user_named = line[11:].strip() == "true"
                elif line.startswith("created_by_session_id:"):
                    created_by = unquote(line[22:].strip()) or None
                elif line.startswith("created_at:"):
                    created_at = unquote(line[11:].strip())
    except OSError:
        return None, False, None, ""
    if block is not None:
        name = " ".join(p for p in block if p)
    return (name or None), user_named, created_by, created_at


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False
    return True


def ancestors():
    out = subprocess.run(["/bin/ps", "-A", "-o", "pid=,ppid="], capture_output=True, text=True).stdout
    parent = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            parent[int(parts[0])] = int(parts[1])
    seen, pid = set(), os.getpid()
    while pid > 1 and pid not in seen:
        seen.add(pid)
        pid = parent.get(pid, 0)
    return seen


def sessions(state, want_own):
    """(the live sessions' chosen names, this session's chosen name or None, why own is None, this
    session's lock pid, its copilot process, or None, this session's id or None). The id, its
    folder's name, is found on every call: ops-talk routes a recap to it (VA-79).

    Several folders can hold this process's copilot pid's lock at once (probe P2, 2026-11-20): each
    child that create_session made (it runs in the parent's process and its folder holds the
    parent's pid's lock), and after /new the old session's folder, which keeps its lock beside the
    new one's. So this session is the newest of those folders by workspace.yaml's created_at,
    leaving out every folder with a created_by_session_id (a child's)."""
    none_error = "no live session folder holds this process's lock"
    names, own, own_error, own_pid, own_id, lock_pid = set(), None, none_error, None, None, None
    mine, candidates = ancestors(), []
    try:
        folders = [e for e in os.scandir(state) if e.is_dir(follow_symlinks=False)]
    except OSError:
        return names, None, f"no session-state folder at {state}", None, None, None
    for folder in folders:
        pids = []
        try:
            for e in os.scandir(folder.path):
                m = re.fullmatch(r"inuse\.(\d+)\.lock", e.name)
                if m:
                    pids.append(int(m.group(1)))
        except OSError:
            continue
        live = [p for p in pids if alive(p)]
        if not live:
            continue
        name, user_named, created_by, created_at = workspace_fields(os.path.join(folder.path, "workspace.yaml"))
        chosen = name if user_named and name else None
        if chosen:
            names.add(chosen)
        if not created_by and any(p in mine for p in live):
            candidates.append((created_at, folder.name, chosen, next(p for p in live if p in mine)))
    if candidates:
        _, own_id, chosen, lock_pid = max(candidates)
        if want_own:
            own, own_pid = chosen, lock_pid
            own_error = None if chosen else "this session has no chosen name (user_named is not true)"
    return names, own, own_error, own_pid, own_id, lock_pid


PROMPT_FLAG = re.compile(r"(-i|--interactive|-p|--prompt)(=.*)?")


def launched_agent(pid):
    """The --agent value of this session's copilot process (its lock's pid), read from its command
    line's words before the first prompt flag (-i, --interactive, -p, --prompt), as the voice hooks'
    launched_as reads them (mac/hooks/common.sh): a first prompt after the flag can quote --agent.
    None when there is none or the process can't be read. Only that value leaves the read."""
    if not pid:
        return None
    out = subprocess.run(["/bin/ps", "-o", "args=", "-p", str(pid)], capture_output=True, text=True).stdout
    prev = None
    for word in out.split()[1:]:
        if PROMPT_FLAG.fullmatch(word):
            return None
        if prev == "--agent":
            return word
        if word.startswith("--agent="):
            return word[len("--agent="):] or None
        prev = word
    return None


def verified_home(mapping):
    try:
        data = json.loads(Path(mapping).read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        return None, f"can't read {mapping}: {e.__class__.__name__}"
    if not isinstance(data, dict) or list(data) != ["home"] or not isinstance(data["home"], str):
        return None, f"{mapping} must hold exactly one home field"
    home = data["home"]
    if not os.path.isabs(home) or os.path.normpath(home) != home:
        return None, "home is not an absolute, normalized path"
    if os.path.realpath(home) != home:
        return None, "home is or passes through a symlink"
    top = subprocess.run(["git", "-C", home, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    if top.returncode or top.stdout.strip() != home:
        return None, "home is not the top of a git checkout"
    return home, None


MOVABLE = ("In Progress", "Blocked")
CLOSED = ("Done", "Canceled")


def queue_rows(queue):
    """(line number, section, ID, Owner, line) for each row of QUEUE.md's tables."""
    rows, col, section = [], None, ""
    for n, line in enumerate(queue.read_text(encoding="utf-8").splitlines(), 1):
        if line.startswith("## "):
            section = line[3:].strip()
        if not line.startswith("|"):
            col = None
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if col is None:
            col = cells.index("Owner") if "Owner" in cells else -1
        elif col >= 0 and col < len(cells) and not set(cells[0]) <= set("-: "):
            rows.append((n, section, cells[0], cells[col], line))
    return rows


def prompt_file():
    """$TMPDIR/ops-handoff-<yyyymmdd-hhmmss>.md, with -2, -3 ... when that file exists."""
    base = os.path.join(os.path.normpath(os.environ.get("TMPDIR") or "/tmp"),
                        "ops-handoff-" + time.strftime("%Y%m%d-%H%M%S"))
    path, n = base + ".md", 1
    while os.path.lexists(path):
        n += 1
        path = f"{base}-{n}.md"
    return path


def supacode():
    """Launch It's Supacode test: the variables it names that are unset or empty, and whether
    supacode is on PATH."""
    missing = [v for v in ("SUPACODE_SOCKET_PATH", "SUPACODE_WORKTREE_ID") if not os.environ.get(v)]
    if not shutil.which("supacode"):
        missing.append("supacode command")
    return missing


def close_line(own, own_pid, log):
    """(the shell line that closes this tab once it is closable, or None, why it is None): this
    folder's close-old-tab.sh with this session's copilot pid, $SUPACODE_TAB_ID, $SUPACODE_WORKTREE_ID
    and its chosen name, each quoted, under nohup in a session of its own (setsid, as the voice's
    hooks detach), its output in log."""
    tab, wt = os.environ.get("SUPACODE_TAB_ID"), os.environ.get("SUPACODE_WORKTREE_ID")
    if not own or not own_pid:
        return None, "no chosen name of its own"
    if not tab or not wt:
        return None, "SUPACODE_TAB_ID or SUPACODE_WORKTREE_ID is empty"
    script = Path(__file__).resolve().parent / "close-old-tab.sh"
    words = " ".join(shlex.quote(str(p)) for p in (script, own_pid, tab, wt, own))
    return (f"nohup /usr/bin/perl -MPOSIX -e 'setsid(); exec @ARGV' {words} > {shlex.quote(log)} "
            "2>&1 < /dev/null &"), None


def main(argv):
    parser = argparse.ArgumentParser(prog="names.py")
    parser.add_argument("--continue", dest="cont", action="store_true")
    parser.add_argument("--name")
    parser.add_argument("--short")
    parser.add_argument("--row", action="append", default=[])
    args = parser.parse_args(argv)

    copilot = Path(os.environ.get("COPILOT_HOME") or Path.home() / ".copilot")
    live, own, own_error, own_pid, own_id, lock_pid = sessions(copilot / "session-state", args.cont)
    agent = launched_agent(lock_pid)
    home, home_error = verified_home(Path(__file__).resolve().parent.parent / "ops-coordinator" / "personal-home.json")
    rows, queue = [], None
    if home:
        queue = Path(home) / "QUEUE.md"
        if queue.is_file() and not queue.is_symlink():
            rows = queue_rows(queue)
        else:
            home_error, queue = "no QUEUE.md at the home", None
    owners = {r[3] for r in rows if r[3]}
    taken = live | owners
    folded = {t.casefold() for t in taken}

    if clean(args.name):
        name = clean(args.name)
    elif own and clean(own):
        name = bump(clean(own))
    elif clean(args.short):
        name = clean(args.short)
    else:
        print("names.py: no name to start from: pass --name or --short", file=sys.stderr)
        return 64
    while name.casefold() in folded:
        name = bump(name)

    missing = supacode()
    result = {"supacode": not missing}
    if missing:
        result["supacode_missing"] = missing
    pf = prompt_file()
    # ops-talk's context file names the asking session's id only when that session is an
    # ops-coordinator, the one agent that takes a recap sent to it as the user's request (VA-79,
    # decision 9): decided from its copilot process's --agent, not from the model's own account.
    result.update({"name": name, "prompt_file": pf, "own": own, "session_id": own_id, "agent": agent,
                   "recap_session_id": own_id if agent == "ops-coordinator" else None})
    if args.cont and own_error:
        result["own_error"] = own_error
    if not own_id:  # own_error then says why no folder matched
        result["session_id_error"] = own_error
    if args.cont:
        result["close"], close_error = close_line(own, own_pid, pf[:-3] + "-close.log")
        if close_error:
            result["close_error"] = close_error
    result["home"] = home
    if home_error:
        result["home_error"] = home_error
    if queue:
        result["queue"] = str(queue)
        ids = set(args.row)
        result["rows"] = [
            {"line": n, "section": s, "text": line}
            for n, s, rid, owner, line in rows
            if (rid in ids and s not in CLOSED) or (own and owner == own and s in MOVABLE)
        ]
        closed = sorted(ids & {r[2] for r in rows if r[1] in CLOSED})
        absent = sorted(ids - {r[2] for r in rows})
        if closed:
            result["rows_closed"] = closed
        if absent:
            result["rows_absent"] = absent
    result["taken"] = sorted(taken)
    print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except SystemExit as e:
        if e.code == 2:  # argparse's bad usage
            sys.exit(64)
        raise
