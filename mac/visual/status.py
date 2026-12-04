"""status.py: the status page's pure parts (specs/archive/mac-status-panel.md), for server.py, and
the tab sidebar's (specs/archive/mac-tab-sidebar.md): Supacode's list outputs, each tab's session and the
listener's background counts made into the sidebar's rows, by repo in Supacode's order.

Standard library only, nothing newer than Python 3.9: the server runs on /usr/bin/python3 -I.
Tested in test_status.py, on saved `claude agents --json`, `zmx list`, `ps`, `supacode` list and
QUEUE.md text in fixtures/.
"""
import json
import os
import re
from urllib.parse import unquote

PAGES = ("status", "summary", "spoken", "reply")   # the up order (Curtis, 2026-11-17, 20:42; spoken before summary until then)
ACTIVITY_STALE_S = 10   # the listener's run/tab-activity.json older than this: the listener stopped, no counts
WALK_LIMIT = 30
ZMX_LINE = re.compile(r"name=(\S+)\s+pid=(\d+)")
WORKTREE_PART = "/.claude/worktrees/"
SPEC_LINK = re.compile(r"\[([^\]]*)\]\(([^)]*)\)")
SPEC_PATH = re.compile(r"[^\s\[\]()]+\.md")   # a bare Spec path, specs/<name>.md (agent-names-and-home step 10)
# A queue row's ID, with any home's prefix (AO-1, VA-16, PO-3).
QUEUE_ID = re.compile(r"[A-Z]+-[0-9]+\Z")
# Every queue item's keys, named as parse_queue names a header cell.
QUEUE_CELLS = ("id", "title", "repo", "spec", "blocked_by", "owner", "added", "note")


def parse_agents(text):
    """The entries in `claude agents --json`'s output, or None when the text isn't a JSON array.
    Anything in the array that isn't an object is left out."""
    try:
        data = json.loads(text or "")
    except ValueError:
        return None
    if not isinstance(data, list):
        return None
    return [entry for entry in data if isinstance(entry, dict)]


def parse_zmx_list(text):
    """{pid: zmx session} from `zmx list`'s lines. A line may start with "→ " for the client's own
    session."""
    found = {}
    for line in (text or "").splitlines():
        match = ZMX_LINE.search(line)
        if match:
            found[int(match.group(2))] = match.group(1)
    return found


def parse_ps(text):
    """{pid: parent pid} from `ps -axo pid=,ppid=`."""
    parents = {}
    for line in (text or "").splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            parents[int(parts[0])] = int(parts[1])
    return parents


def tab_hops(pid, zmx_pids, parents):
    """(the zmx session whose pid is this pid or an ancestor of it, the steps up to it), walking
    parents at most WALK_LIMIT steps, or (None, None)."""
    if not isinstance(pid, int) or isinstance(pid, bool):
        return None, None
    for hops in range(WALK_LIMIT + 1):
        if pid in zmx_pids:
            return zmx_pids[pid], hops
        if pid not in parents:
            return None, None
        pid = parents[pid]
    return None, None


def tab_of(pid, zmx_pids, parents):
    """The zmx session whose pid is this pid or an ancestor of it, walking parents at most
    WALK_LIMIT steps, or None. A tab's Claude sits a few levels below its zmx pid (claude, then
    -/bin/zsh, then /usr/bin/login, the pid zmx list gives); a background worker's sits under
    `claude bg-pty-host`, so it has none."""
    return tab_hops(pid, zmx_pids, parents)[0]


def tab_sessions(agents, zmx_pids, parents):
    """{zmx session: its `claude agents --json` entry} for each tab running an interactive Claude
    Code session. With several in one tab, the one whose process is the fewest steps below the zmx
    pid wins, and on a tie the first listed, as the listener's claudeSessions keeps one."""
    found = {}
    for entry in agents or []:
        if entry.get("kind") != "interactive":
            continue
        tab, hops = tab_hops(entry.get("pid"), zmx_pids, parents)
        if tab is not None and (tab not in found or hops < found[tab][0]):
            found[tab] = (hops, entry)
    return {tab: entry for tab, (hops, entry) in found.items()}


def tab_session(tab_id):
    """The zmx session of a Supacode tab ID, as the Stop hook's focused(): supa- and the ID in
    lowercase. None for no ID."""
    tab_id = (tab_id or "").strip()
    return "supa-" + tab_id.lower() if tab_id else None


def parse_ids(text):
    """The IDs in a `supacode repo list`, `worktree list` or `tab list` output, one a line, in order."""
    return [line.strip() for line in (text or "").splitlines() if line.strip()]


def id_path(supacode_id):
    """A repo's or worktree's ID as its path: the ID is the path percent-encoded, ending in /."""
    return unquote(supacode_id)


def folder_name(path):
    return os.path.basename(path.rstrip("/")) or path


def activity_counts(data, now):
    """{zmx session: background count} from the listener's run/tab-activity.json, parsed
    ({"at": <epoch seconds>, "tabs": {<zmx session>: {"background": <n>}}}), or {} when it isn't
    that or its at is more than ACTIVITY_STALE_S from now (the listener stopped). A tab without a
    whole number of 0 or more has no count."""
    if not isinstance(data, dict) or not number(data.get("at")) or abs(now - data["at"]) > ACTIVITY_STALE_S:
        return {}
    tabs = data.get("tabs")
    counts = {}
    for session, entry in (tabs.items() if isinstance(tabs, dict) else []):
        count = entry.get("background") if isinstance(entry, dict) else None
        if isinstance(count, int) and not isinstance(count, bool) and count >= 0:
            counts[session] = count
    return counts


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def sidebar_inputs_ok(agents, zmx_pids, parents, repos, worktrees):
    """Whether the sidebar's inputs all answered: `claude agents --json` (not None), `zmx list`,
    `ps`, `supacode repo list` and `worktree list` (each something). A failed command gives empty
    output, so with any of them empty the server sends no sidebar (None) rather than rows that
    would leave a Claude Code tab out, which the page would show as not one (decision 16)."""
    return agents is not None and bool(zmx_pids) and bool(parents) and bool(repos) and bool(worktrees)


def parse_recent_tabs(text):
    """The tab IDs in the listener's run/recent-tabs.json (a JSON array of strings, most recent
    first), as VoiceCore's parseRecentTabs reads it: none when the file is missing or isn't an array
    of strings, and no empty ones."""
    try:
        tabs = json.loads(text or "null")
    except ValueError:
        return []
    if not isinstance(tabs, list) or not all(isinstance(t, str) for t in tabs):
        return []
    return [t for t in tabs if t]


def build_sidebar(repos, worktrees, worktree_tabs, sessions, activity, now, contexts=None, recent=None,
                  waiting=None):
    """The sidebar's rows, one flat list: [{"tab", "session", "name", "repo" (its repo's folder
    name), "status", "waitingFor", "summary_waiting" (its session is in waiting, the zmx sessions
    with a waiting summary), "background" when the listener counted one, "context" when the
    tab's transcript or event log gave one, and for Copilot "context_window"}]. repos and worktrees
    are the `supacode repo list` and `worktree list --not-archived` IDs, worktree_tabs {worktree ID:
    its tab IDs}, sessions {zmx session: the tab's session of the Mac's agent, an agents entry},
    activity the listener's file parsed (activity_counts, at now), contexts {zmx session: Claude
    Code's context tokens, or Copilot's (tokens, maxPromptTokens or None)}, recent the listener's
    recent tabs, most recent first (parse_recent_tabs). The rows come in the D-pad's order
    (specs/archive/mac-tab-sidebar.md, decision 17; VoiceCore's walkOrder): recent's first, matched by
    their zmx session, then the tabs not in it in Supacode's order, worktrees in `worktree list`'s
    and each one's tabs in theirs. A row's repo is the repo whose path is the longest prefix of its
    worktree's, or with none the worktree's own folder. A tab with no session gets no row, and an
    ID in recent with no row is skipped."""
    counts = activity_counts(activity, now)
    repo_paths = [id_path(r) for r in repos]
    rows = []
    for worktree in worktrees:
        path = id_path(worktree)
        owners = [i for i, repo in enumerate(repo_paths) if path.startswith(repo)]
        owner = max(owners, key=lambda i: len(repo_paths[i])) if owners else None
        repo = folder_name(repo_paths[owner] if owner is not None else path)
        for tab in worktree_tabs.get(worktree, []):
            session = tab_session(tab)
            entry = sessions.get(session)
            if entry is None:
                continue
            row = {"tab": tab, "session": session, "repo": repo,
                   "name": entry.get("name") or folder_name(repo_of(entry.get("cwd"))[0] or ""),
                   "status": entry.get("status"), "waitingFor": entry.get("waitingFor"),
                   "summary_waiting": session in (waiting or ())}
            if session in counts:
                row["background"] = counts[session]
            context = (contexts or {}).get(session)
            if isinstance(context, tuple):   # Copilot's (tokens, maxPromptTokens or None)
                context, window = context
                if isinstance(window, int):
                    row["context_window"] = window
            if isinstance(context, int):
                row["context"] = context
            rows.append(row)
    recent = recent or []
    rank = {}
    for i, tab in enumerate(recent):
        rank.setdefault(tab_session(tab), i)
    return sorted(rows, key=lambda row: rank.get(row["session"], len(recent)))   # stable: the rest keep Supacode's order


def repo_of(cwd):
    """(repo path, worktree name or None). A cwd containing /.claude/worktrees/<name> belongs to the
    repo before that part; any other cwd is its own repo."""
    cwd = cwd or ""
    at = cwd.find(WORKTREE_PART)
    if at < 0:
        return cwd, None
    name = cwd[at + len(WORKTREE_PART):].split("/")[0]
    return cwd[:at], name or None


def build_status(agents, tabs, front, waiting, voice_on, queue):
    """The status that /status returns: the sessions grouped by repo (ordered by the repo's folder
    name, case-insensitively; each group's sessions oldest first), the voice's state and the queue.
    agents is parse_agents' result, tabs {sessionId: zmx session}, front the zmx session in front
    or None, waiting the set of zmx sessions with a waiting summary, queue parse_queue's result.
    With agents None, agents_ok is False and there are no groups."""
    groups = {}
    for entry in agents or []:
        path, worktree = repo_of(entry.get("cwd"))
        repo = os.path.basename(path.rstrip("/")) or path
        sid = entry.get("sessionId")
        tab = tabs.get(sid)
        kind = entry.get("kind")
        group = groups.setdefault(path, {"repo": repo, "path": path, "sessions": []})
        group["sessions"].append({
            "sessionId": sid,
            "name": entry.get("name") or repo,
            "kind": kind,
            "status": entry.get("status"),
            "waitingFor": entry.get("waitingFor"),
            "startedAt": entry.get("startedAt"),
            "worktree": worktree,
            "tab": tab,
            "front": tab is not None and tab == front,
            "summary_waiting": tab is not None and tab in waiting,
            "done": kind == "background" and entry.get("state") == "done",
        })
    ordered = sorted(groups.values(), key=lambda g: (g["repo"].lower(), g["path"]))
    for group in ordered:
        group["sessions"].sort(key=lambda s: s["startedAt"] if isinstance(s["startedAt"], (int, float)) else 0)
    return {"voice_on": bool(voice_on), "front": front, "agents_ok": agents is not None,
            "groups": ordered, "queue": queue}


# A Claude Code tab's context tokens (specs/archive/mac-tab-sidebar.md, step 2), from its transcript's tail.
# Only the usage numbers leave the read: a line is parsed only when it holds ASSISTANT_MARK, and of a
# parsed record only isSidechain, message.model and the four USAGE_FIELDS are looked at. Nothing else
# is kept, returned or logged.
ASSISTANT_MARK = '"type":"assistant"'
USAGE_FIELDS = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens")
DEFAULT_CONTEXT_MARKS = (250000, 450000)   # config.sh's VA_CONTEXT_WARN


def claude_usage(record):
    """A transcript record's context, by the hooks' rule (mac/hooks/common.sh's context_size, for
    stop.sh's context warning): an
    assistant record not on a sidechain, whose model isn't <synthetic>, with a message.usage, gives
    input_tokens + cache_creation_input_tokens + cache_read_input_tokens + output_tokens, a missing
    or non-numeric field counting as 0. None for any other record."""
    if not isinstance(record, dict) or record.get("type") != "assistant" or record.get("isSidechain") is True:
        return None
    message = record.get("message")
    if not isinstance(message, dict) or message.get("model") == "<synthetic>":
        return None
    usage = message.get("usage")
    if not isinstance(usage, dict):
        return None
    return sum(int(usage[f]) if number(usage.get(f)) else 0 for f in USAGE_FIELDS)


def claude_context(tail_text):
    """The context of a transcript's tail: the last qualifying record's (claude_usage), or None.
    A line without ASSISTANT_MARK is never parsed; one that doesn't parse (the tail's cut first
    line, a half-written last one) is skipped. Lines end at "\\n" only, as jq -R splits them:
    splitlines() would also split at U+2028, which JSON leaves raw inside a string."""
    found = None
    for line in (tail_text or "").split("\n"):
        if ASSISTANT_MARK not in line:
            continue
        try:
            usage = claude_usage(json.loads(line))
        except ValueError:
            continue
        if usage is not None:
            found = usage
    return found


def project_folder(cwd):
    """A cwd's folder under ~/.claude/projects, as Navigation.swift's projectFolder: every character
    that isn't an ASCII letter or digit made -."""
    return "".join(c if c.isascii() and c.isalnum() else "-" for c in cwd)


def context_marks(text):
    """The context marks from VA_VISUAL_CONTEXT_MARKS, VA_CONTEXT_WARN's sizes space-separated, as
    whole numbers in order; DEFAULT_CONTEXT_MARKS when it is missing or holds no such number."""
    marks = sorted(int(w) for w in (text or "").split() if w.isdigit() and int(w) > 0)
    return marks or list(DEFAULT_CONTEXT_MARKS)


# Copilot mode (VA_AGENT=copilot; specs/archive/mac-tab-sidebar.md, step 6): its sessions as the listener
# finds them (Navigation.swift's copilotLockPid, copilotSessionFiles, claudeSessions, copilotTitle),
# and its context from events.jsonl's session.usage_record lines, under step 2's rule: a line is
# parsed only when it holds USAGE_RECORD_MARK, and only interactionType and the three token numbers
# are looked at.
USAGE_RECORD_MARK = '"session.usage_record"'
COPILOT_COMPACT_SHARE = 0.8   # Copilot compacts at about this share of maxPromptTokens; the page marks from it


def copilot_lock_pid(name):
    """The pid in a Copilot lock file's name, inuse.<pid>.lock, or None."""
    if name.startswith("inuse.") and name.endswith(".lock"):
        pid = name[len("inuse."):-len(".lock")]
        if pid.isdigit():
            return int(pid)
    return None


def yaml_value(text, key):
    """A top-level `key:` line's value in a workspace.yaml, unquoted as copilotTitle does, or None
    when it is missing or empty. No other line is looked at."""
    for line in (text or "").split("\n"):
        if not line.startswith(key + ":"):
            continue
        value = line[len(key) + 1:].strip()
        if len(value) > 1 and value[0] in "\"'" and value[-1] == value[0]:
            quote, value = value[0], value[1:-1]
            value = value.replace('\\"', '"').replace("\\\\", "\\") if quote == '"' else value.replace("''", "'")
        return value or None
    return None


def parse_copilot_status(text):
    """One hooks' run/copilot-sessions/<pid>.json: (pid, {"sessionId", "cwd", "status"}), or None
    without a whole pid, a sessionId and a cwd, as the listener's parseSessionFile."""
    try:
        data = json.loads(text or "")
    except ValueError:
        return None
    if not isinstance(data, dict):
        return None
    pid, sid, cwd = data.get("pid"), data.get("sessionId"), data.get("cwd")
    if not isinstance(pid, int) or isinstance(pid, bool) or not isinstance(sid, str) or not sid \
            or not isinstance(cwd, str) or not cwd:
        return None
    status = data.get("status")
    return pid, {"sessionId": sid, "cwd": cwd, "status": status if isinstance(status, str) else None}


def copilot_entries(locks, statuses, workspaces, parents):
    """Copilot's live sessions as agents entries, in the listener's order (copilotSessionFiles): one
    per lock (pid, sessionId), its status from the hooks' file with the same pid, those with no
    status first; then the hooks' files with no lock. Only processes still running (in parents, `ps`'s)
    count. Each entry is {"pid", "sessionId", "cwd", "name", "status", "kind": "interactive"}, its
    name and cwd from its workspace.yaml's (workspaces {sessionId: (name, cwd)}), the cwd falling back
    to the status file's."""
    by_pid = dict(statuses)
    locked = {pid for pid, _ in locks}

    def entry(pid, sid, status_file):
        name, cwd = workspaces.get(sid, (None, None))
        return {"pid": pid, "sessionId": sid, "cwd": cwd or (status_file or {}).get("cwd") or "", "name": name,
                "status": (status_file or {}).get("status"), "kind": "interactive"}

    from_locks = [entry(pid, sid, by_pid.get(pid)) for pid, sid in locks]
    unlocked = [entry(pid, s["sessionId"], s) for pid, s in statuses if pid not in locked]
    ordered = [e for e in from_locks if e["status"] is None] + [e for e in from_locks if e["status"] is not None] + unlocked
    return [e for e in ordered if e["pid"] in parents]


def copilot_usage(record):
    """A session.usage_record's (inputTokens + outputTokens, maxPromptTokens or None) when its
    data.usage.interactionType is conversation-agent (the main agent's; a subagent's is
    conversation-subagent), else None. inputTokens already holds the cache tokens."""
    if not isinstance(record, dict) or record.get("type") != "session.usage_record":
        return None
    data = record.get("data")
    usage = data.get("usage") if isinstance(data, dict) else None
    if not isinstance(usage, dict) or usage.get("interactionType") != "conversation-agent":
        return None
    total = sum(int(usage[f]) if number(usage.get(f)) else 0 for f in ("inputTokens", "outputTokens"))
    window = usage.get("maxPromptTokens")
    return total, int(window) if number(window) and window > 0 else None


def copilot_context(tail_text):
    """The context of an events.jsonl tail: the last main-agent usage record's (copilot_usage), or
    None. A line without USAGE_RECORD_MARK is never parsed; lines end at "\\n" only."""
    found = None
    for line in (tail_text or "").split("\n"):
        if USAGE_RECORD_MARK not in line:
            continue
        try:
            usage = copilot_usage(json.loads(line))
        except ValueError:
            continue
        if usage is not None:
            found = usage
    return found


def next_page(current, step):
    """The page after a step: up moves one place on in PAGES, wrapping, down one place back, and a
    page's own name sets that page. Any other step gives None. An unknown current counts as
    summary."""
    at = PAGES.index(current) if current in PAGES else PAGES.index("summary")
    if step in PAGES:
        return step
    if step == "up":
        return PAGES[(at + 1) % len(PAGES)]
    if step == "down":
        return PAGES[(at - 1) % len(PAGES)]
    return None


def queue_cells(line):
    """A QUEUE.md table line's cells, split on "|" (the format allows none inside a cell)."""
    return [cell.strip() for cell in line.strip().strip("|").split("|")]


def queue_path(home_text):
    """The home's QUEUE.md (specs/archive/home-queue.md, decisions 9 and 11) from ~/.claude/home.json's text,
    {"home": "<absolute path>"}, or None when there is no file, it isn't that JSON or its home is
    empty."""
    try:
        data = json.loads(home_text or "")
    except ValueError:
        return None
    home = data.get("home") if isinstance(data, dict) else None
    if not isinstance(home, str) or not home:
        return None
    return os.path.join(home, "QUEUE.md")


def parse_queue(text):
    """The home's QUEUE.md (the ops-coordinator skill's "Work queue") as {"sections": [{"name",
    "items"}]} in the file's order, or None for no file. Each item is read from a table row whose ID
    cell is capital letters, a hyphen and a number (QUEUE_ID, any prefix), its cells named by the
    table's header row ("Blocked by" as blocked_by), in any order:
    every key in QUEUE_CELLS is there, "" for a missing column or cell, plus any other column the
    header names. Any other table line but the |---| one is a header row. spec and spec_path come
    from [name](path), the old form, or from a bare path ending in .md, the form since
    specs/agent-names-and-home.md step 10 (the path inside the row's repo, specs/<name>.md, which
    the home's projects.json resolves), spec its file name without .md; any other text is spec
    alone. blocked_by is split on ", ". A section holding "None." has no items."""
    if text is None:
        return None
    sections = []
    header = []
    for line in text.splitlines():
        if line.startswith("## "):
            sections.append({"name": line[3:].strip(), "items": []})
        elif line.startswith("|") and not line.startswith("|-"):
            cells = dict(zip(header, queue_cells(line)))
            if not QUEUE_ID.match(cells.get("id", "")):
                header = [cell.lower().replace(" ", "_") for cell in queue_cells(line)]
            elif sections:
                item = dict.fromkeys(QUEUE_CELLS, "")
                item.update(cells)
                link = SPEC_LINK.fullmatch(item["spec"])
                if link:
                    item["spec"], item["spec_path"] = link.group(1), link.group(2)
                elif SPEC_PATH.fullmatch(item["spec"]):
                    item["spec"], item["spec_path"] = os.path.basename(item["spec"])[:-3], item["spec"]
                else:
                    item["spec_path"] = ""
                item["blocked_by"] = item["blocked_by"].split(", ") if item["blocked_by"] else []
                sections[-1]["items"].append(item)
    return {"sections": sections}
