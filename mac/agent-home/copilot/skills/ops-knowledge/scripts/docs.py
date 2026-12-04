"""ops-knowledge's helper: the store's root, guarded entity and activity-note writes, and checks.

The store's format and protocols are core.md's. Reading needs only rg (core.md, Retrieval), so this
helper is for writes and checks. Every store command takes --home-file, the agent's home file (the
skill's text names it), since the helper names none itself (specs/knowledge-management.md, G2).
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

try:
    import yaml
except ImportError:
    sys.exit("ops-knowledge requires PyYAML (run it with uv run --no-config --no-project --with pyyaml).")


FACT_TYPES = {"person", "team", "system", "dataset", "metric", "process", "concept"}
NARRATIVE_TYPES = {"domain", "project", "overview", "decision", "goal", "principle"}
TYPES = FACT_TYPES | NARRATIVE_TYPES
KINDS = {"decision", "action", "commitment", "change", "blocker", "status"}
FOLDERS = ("entities", "activity", "inbox", "archive")
SLUG = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*\Z")
NOTE_ID = re.compile(r"(\d{4}-\d{2})-\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*\Z")
MONTH = re.compile(r"\d{4}-\d{2}\Z")
DAY = re.compile(r"\d{4}-\d{2}-\d{2}\Z")
DATETIME = re.compile(r"(\d{4}-\d{2}-\d{2})T\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:\d{2})?\Z")
LINK = re.compile(r"\[\[([a-z0-9]+(?:-[a-z0-9]+)*)\]\]\Z")
SHA = re.compile(r"[0-9a-f]{64}\Z")
MAX_BYTES = 8 * 1024 * 1024
# A verified date older than this is listed by check as stale, never failed (open E; review S7).
STALE_DAYS = 180
# The kept older names (decision 2): a store config, its legacy name, and the save's temp prefix.
BINDING = ".fd-docs.yaml"
LEGACY_BINDING = ".fd-kb.yaml"
TEMP_PREFIX = ".fd-docs-"
WIKI = re.compile(r"\[\[([^\]\n]+)\]\]")
MARKDOWN = re.compile(r"(?<!!)\[[^\]\n]*\]\(([^)\n]+)\)")
SECRET = re.compile(
    r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----"
    r"|(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{30,})"
    r"|AKIA[A-Z0-9]{16}"
    r"|(?im:^\s*(?:api[_-]?key|password|access[_-]?token)\s*[:=]\s*"
    r"['\"]?(?!<|example\b|placeholder\b|redacted\b)[A-Za-z0-9_/-]{16,})"
)


class KbError(Exception):
    def __init__(self, message, **details):
        super().__init__(message)
        # Values the refusal's next step needs (an archived handoff's reset), printed with the error.
        self.details = details


class UniqueLoader(yaml.SafeLoader):
    pass


def unique_mapping(loader, node):
    result = {}
    for key, value in node.value:
        name = loader.construct_object(key)
        if not isinstance(name, str) or name in result:
            raise KbError("YAML mapping keys must be unique strings.")
        result[name] = loader.construct_object(value)
    return result


UniqueLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, unique_mapping)
# Dates stay strings (`verified`, a note's `date`), so a month or a datetime keeps its precision.
UniqueLoader.yaml_implicit_resolvers = {
    first: [(tag, rx) for tag, rx in resolvers if tag != "tag:yaml.org,2002:timestamp"]
    for first, resolvers in yaml.SafeLoader.yaml_implicit_resolvers.items()
}


def slug(value):
    if not SLUG.fullmatch(value):
        raise KbError("Expected a lowercase-hyphenated canonical slug.")
    return value


def safe_path(value):
    path = Path(value).expanduser()
    if ".." in path.parts:
        raise KbError("Parent traversal is not permitted in supplied paths.")
    path = path.absolute()
    for component in [*reversed(path.parents), path]:
        if component.is_symlink():
            raise KbError("Symlink components are not permitted.")
    return path


def safe_name(path):
    name = path.name.lower()
    if (
        name.startswith(".env")
        or name in {"id_rsa", "id_ed25519", "credentials", "credentials.json"}
        or re.search(r"(?:^|[._-])(?:credentials|secrets|private-key)(?:[._-]|$)", name)
    ):
        raise KbError("Excluded credential/environment input.")


def read_bytes(path):
    path = safe_path(path)
    safe_name(path)
    if not stat.S_ISREG(path.lstat().st_mode):
        raise KbError("Only regular files are supported.")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise KbError("Only regular files are supported.")
        if info.st_size > MAX_BYTES:
            raise KbError("Input exceeds the bounded 8 MiB static-file limit.")
        with os.fdopen(fd, "rb", closefd=False) as stream:
            data = stream.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            raise KbError("Input grew beyond the static-file limit.")
        return data
    finally:
        os.close(fd)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def text_from(data):
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        raise KbError("Input must be UTF-8 text.") from None
    if "\x00" in text:
        raise KbError("Binary input is not supported.")
    return text


def screen(text):
    if SECRET.search(text):
        raise KbError("Excluded likely credential content; no content returned.")
    return text


def empty_gitkeep(path):
    """An empty .gitkeep, which git needs to track an empty folder; every listing skips it."""
    return (path.name == ".gitkeep" and not path.is_symlink() and path.is_file()
            and path.stat().st_size == 0)


def extract(source):
    path = safe_path(source)
    if path.suffix.lower() not in {".md", ".py", ".sql", ".ipynb"}:
        raise KbError("Supported sources are Markdown, Python, SQL, and notebooks.")
    raw = read_bytes(path)
    text = text_from(raw)
    if path.suffix.lower() == ".ipynb":
        try:
            notebook = json.loads(text)
        except (ValueError, RecursionError):
            raise KbError("Malformed notebook JSON.") from None
        if not isinstance(notebook, dict) or not isinstance(notebook.get("cells"), list):
            raise KbError("Notebook must contain a cells list.")
        cells = []
        for index, cell in enumerate(notebook["cells"]):
            if not isinstance(cell, dict) or cell.get("cell_type") not in {"code", "markdown", "raw"}:
                raise KbError("Malformed notebook cell.")
            if cell["cell_type"] == "raw":
                continue
            content = cell.get("source")
            if isinstance(content, list) and all(isinstance(x, str) for x in content):
                content = "".join(content)
            if not isinstance(content, str):
                raise KbError("Notebook cell source must be text.")
            cells.append(f"## Cell {index} ({cell['cell_type']})\n\n{content}")
        text = "\n\n".join(cells)
    return {"path": str(path), "sha256": digest(raw), "text": screen(text)}


def handoff_bundle(value=None):
    """The handoff skill: --handoff-bundle, else this skill's sibling folder (G2)."""
    if value is not None:
        return safe_path(value)
    return safe_path(Path(__file__).resolve().parents[2] / "ops-ingest-handoff")


def intake(root, handoff, handoff_bundle_path=None):
    """Validate one handoff through the handoff skill's helper; return its body while a store waits."""
    bundle = handoff_bundle(handoff_bundle_path)
    root = safe_path(root)
    require_store(root)
    archive = safe_path(root / "archive")
    if not archive.is_dir():
        raise KbError("Handoff intake requires an existing archive folder; nothing initialized.")
    supplied = Path(handoff).expanduser()
    path = safe_path(supplied if supplied.is_absolute() else root / supplied)
    if path.parent not in {root / "inbox", archive} or path.suffix != ".md":
        raise KbError("Intake requires one exact Markdown handoff directly in inbox or archive.")
    slug(path.stem)
    safe_name(path)
    helper = safe_path(bundle / "scripts" / "handoff.py")
    for dependency in (bundle / "SKILL.md", bundle / "references" / "contract.md", helper):
        if not safe_path(dependency).is_file():
            raise KbError("The ops-ingest-handoff skill is unavailable; add is blocked, not other actions.")
    raw = read_bytes(path)
    screen(text_from(raw))
    process = subprocess.run(
        [sys.executable, str(helper), "validate", "--root", str(root), "--file", str(path)],
        capture_output=True, text=True,
    )
    if process.returncode:
        try:
            failure = json.loads(process.stderr)
        except ValueError:
            raise KbError(
                f"Handoff validation failed (exit {process.returncode}); its diagnostic was not JSON."
            ) from None
        if not isinstance(failure, dict) or not isinstance(failure.get("error"), str):
            raise KbError("Handoff validation failed with an invalid error response.")
        raise KbError("Handoff validation failed: " + screen(failure["error"]))
    try:
        result = json.loads(process.stdout)
    except ValueError:
        raise KbError("Handoff validation returned invalid JSON.") from None
    if not isinstance(result, dict) or result.get("snapshot") != digest(raw):
        raise KbError("Handoff drift or invalid validation result; nothing captured.")
    if (
        result.get("action") != "validate" or result.get("path") != str(path)
        or any(not isinstance(result.get(key), list) for key in ("stores", "placed", "pending"))
    ):
        raise KbError("Handoff validation returned an invalid result shape.")
    if digest(read_bytes(path)) != result["snapshot"]:
        raise KbError("Handoff drift after validation; nothing captured.")
    if result["pending"] and path.parent == archive:
        raise KbError("An archived handoff with a store still pending needs reset first.",
                      root=str(root), path=str(path), snapshot=result["snapshot"],
                      pending=result["pending"])
    result["helper"] = str(helper)
    if result["pending"]:
        lines = raw.splitlines(keepends=True)
        closing = next(i for i in range(1, len(lines)) if lines[i].rstrip(b"\r\n") == b"---")
        result["text"] = text_from(b"".join(lines[closing + 1:]))
    return result


def front_matter(text, what):
    """(fields, lines, body) of a file opening with a --- block of one-line YAML fields."""
    if not text.startswith("---\n") or "\n---\n" not in text[4:]:
        raise KbError(f"{what} requires delimited YAML front matter.")
    header, body = text[4:].split("\n---\n", 1)
    lines = header.splitlines()
    if not lines or any(not re.fullmatch(r"[a-z_]+: .+", line) for line in lines):
        raise KbError("Each front matter field must occupy one key/value line.")
    try:
        meta = yaml.load(header, Loader=UniqueLoader)
    except yaml.YAMLError:
        raise KbError("Invalid YAML front matter; content omitted.") from None
    if not isinstance(meta, dict):
        raise KbError(f"{what} front matter must be a mapping.")
    return meta, lines, body


def flow_list(meta, lines, key):
    value = meta[key]
    line = next(line for line in lines if line.startswith(key + ": "))
    if not line.split(": ", 1)[1].startswith("[") or not isinstance(value, list):
        raise KbError(f"{key} must use a YAML flow list.")
    if any(not isinstance(x, str) or not x.strip() for x in value):
        raise KbError(f"{key} requires nonempty strings.")
    if len(set(value)) != len(value):
        raise KbError(f"{key} repeats a value.")
    return value


def substantive(value):
    return any(
        re.search(r"[A-Za-z0-9]", line)
        for line in value.splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    )


def real_day(value):
    if not isinstance(value, str) or not DAY.fullmatch(value):
        return False
    try:
        datetime.date.fromisoformat(value)
    except ValueError:
        return False
    return True


def opening_words(body):
    """Prose words of the opening (to the first `## `), without list lines: a member list is no summary."""
    words = 0
    for line in ("\n" + body).split("\n## ", 1)[0].splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith(("#", "- ", "* ")) or re.match(r"\d+[.)] ", stripped):
            continue
        words += len(stripped.split())
    return words


def opening_needed(members):
    """The prose words a hub's opening needs for its member count (open E's threshold, our choice)."""
    return min(100, 25 + 5 * members)


def parse_entity(text, name):
    slug(name)
    meta, lines, body = front_matter(text, "Entity")
    if set(meta) - {"type", "description", "aliases", "part_of", "verified", "parent_goals", "supports"}:
        raise KbError("Unsupported entity front matter fields.")
    if meta.get("type") != "goal" and {"parent_goals", "supports"} & meta.keys():
        raise KbError("Typed goal relationships are only permitted on goals.")
    if not isinstance(meta.get("type"), str) or meta["type"] not in TYPES:
        raise KbError("Unsupported or missing entity type.")
    if not isinstance(meta.get("description"), str) or not meta["description"].strip():
        raise KbError("Entity requires a nonempty string description.")
    if "verified" in meta and not real_day(meta["verified"]):
        raise KbError("verified must be a YYYY-MM-DD date.")
    for key in ("aliases", "part_of", "parent_goals", "supports"):
        if key in meta:
            flow_list(meta, lines, key)
    memberships = []
    for value in meta.get("part_of", []):
        match = LINK.fullmatch(value)
        if not match:
            raise KbError("Membership must contain canonical hub wikilinks.")
        memberships.append(match[1])
    components = re.search(r"(?m)^## Components[ \t]*\n([\s\S]*?)(?=^#{1,2} |\Z)", body)
    hub = meta["type"] in {"domain", "project"} or (
        meta["type"] == "system" and components is not None and substantive(components[1])
    )
    if not hub and not memberships:
        raise KbError("Non-hub entity requires at least one part_of hub.")
    if name in memberships:
        raise KbError("Self-membership is not permitted.")
    goal_links = {}
    for key in ("parent_goals", "supports"):
        if key not in meta:
            continue
        targets = []
        for value in meta[key]:
            match = LINK.fullmatch(value)
            if not match or match[1] == name:
                raise KbError("Goal relationships require canonical, non-self goal wikilinks.")
            targets.append(match[1])
        goal_links[key] = targets
    if not substantive(body):
        raise KbError("Empty entity/hub scaffolding is not permitted.")
    return {
        "slug": name, "type": meta["type"], "description": meta["description"],
        "aliases": meta.get("aliases", []), "part_of": memberships,
        "verified": meta.get("verified"), "hub": bool(hub), "body": body,
        **goal_links,
    }


def parse_note(text, note_id):
    """An activity note (core.md, Activity notes), checked against its own id."""
    match = NOTE_ID.fullmatch(note_id)
    if not match:
        raise KbError("A note id is YYYY-MM-DD-<slug>.")
    meta, lines, body = front_matter(text, "Note")
    allowed = {"description", "date", "kind", "entities", "source", "observed", "supersedes", "retracts"}
    if set(meta) - allowed:
        raise KbError("Unsupported note front matter fields.")
    missing = {"description", "date", "kind", "entities", "source"} - set(meta)
    if missing:
        raise KbError("Note lacks " + ", ".join(sorted(missing)) + ".")
    for key in ("description", "source"):
        if not isinstance(meta[key], str) or not meta[key].strip():
            raise KbError(f"Note requires a nonempty string {key}.")
    date, observed = meta["date"], meta.get("observed")
    if observed is not None and not real_day(observed):
        raise KbError("observed must be a YYYY-MM-DD date.")
    if not isinstance(date, str):
        raise KbError("date must be a string.")
    full = DATETIME.fullmatch(date)
    if real_day(date) or (full and real_day(full[1])):
        day = date[:10]
    elif date == "unknown" or (MONTH.fullmatch(date) and real_day(date + "-01")):
        # A month-only or unknown date files under the observed day (core.md; review S11).
        if observed is None:
            raise KbError("A month-only or unknown date needs observed: <YYYY-MM-DD>.")
        if date != "unknown" and observed[:7] < date:
            raise KbError("observed is before the month the note's date names.")
        day = observed
    else:
        raise KbError("date is YYYY-MM, YYYY-MM-DD, an ISO datetime, or unknown.")
    if not note_id.startswith(day + "-"):
        raise KbError(f"The note id must start with its filing day, {day}.")
    if meta["kind"] not in KINDS:
        raise KbError("kind is one of " + ", ".join(sorted(KINDS)) + ".")
    entities = []
    for value in flow_list(meta, lines, "entities"):
        link = LINK.fullmatch(value)
        if not link:
            raise KbError("entities holds canonical [[slug]] links.")
        entities.append(link[1])
    if not entities:
        raise KbError("A note links at least one entity.")
    if "supersedes" in meta and "retracts" in meta:
        raise KbError("A note supersedes or retracts one note, not both.")
    earlier = {}
    for key in ("supersedes", "retracts"):
        if key in meta:
            if not isinstance(meta[key], str) or not NOTE_ID.fullmatch(meta[key]) or meta[key] == note_id:
                raise KbError(f"{key} names another note's id.")
            earlier[key] = meta[key]
    if not substantive(body):
        raise KbError("A note needs a body: what happened and why.")
    return {
        "id": note_id, "month": match[1], "description": meta["description"], "date": date,
        "observed": observed, "kind": meta["kind"], "entities": entities, "source": meta["source"],
        **earlier,
    }


def goal_relationships(entity, get):
    """Check hierarchy within the caller's exact approved, freshness-guarded scope."""
    visited = set()

    def visit(current, chain):
        name = current["slug"]
        if name in chain:
            raise KbError("Goal hierarchy contains a cycle.")
        if name in visited:
            return
        visited.add(name)
        for key in ("parent_goals", "supports"):
            for target in current.get(key, []):
                parent = get(target)
                if parent["type"] != "goal":
                    raise KbError("Goal relationship target is not a goal.")
                if key == "parent_goals":
                    visit(parent, chain | {name})

    visit(entity, set())


def entity_paths(root, selected=None):
    root = safe_path(root)
    folder = safe_path(root / "entities")
    if not folder.is_dir():
        raise KbError("Store requires a regular entities directory.")
    if selected:
        paths = [folder / f"{slug(name)}.md" for name in dict.fromkeys(selected)]
    else:
        paths = []
        for path in sorted(folder.iterdir()):
            safe_path(path)
            if empty_gitkeep(path):
                continue
            if path.is_dir() or path.suffix != ".md" or not path.is_file():
                raise KbError("Entities must be flat regular Markdown files.")
            slug(path.stem)
            paths.append(path)
    for path in paths:
        safe_path(path)
        safe_name(path)
        if not path.is_file():
            raise KbError("An approved entity file is missing or not regular.")
    return {path.stem: path for path in paths}


def note_paths(root):
    """Every activity note by id: activity/YYYY-MM/<id>.md, each in its own id's month."""
    folder = safe_path(Path(root) / "activity")
    if not folder.is_dir():
        raise KbError("Store has no activity folder; init adds it.")
    found = {}
    for month in sorted(folder.iterdir()):
        safe_path(month)
        if empty_gitkeep(month):
            continue
        if not month.is_dir() or not MONTH.fullmatch(month.name):
            raise KbError("activity/ holds only YYYY-MM month folders.")
        for path in sorted(month.iterdir()):
            safe_path(path)
            if empty_gitkeep(path):
                continue
            if path.is_dir() or path.suffix != ".md" or not path.is_file():
                raise KbError("A month folder holds only Markdown notes.")
            match = NOTE_ID.fullmatch(path.stem)
            if not match or match[1] != month.name:
                raise KbError(f"Misnamed or misfiled note: {month.name}/{path.name}.")
            found[path.stem] = path
    return found


def load_entity(path):
    raw = read_bytes(path)
    entity = parse_entity(screen(text_from(raw)), path.stem)
    entity.update(path=str(path), sha256=digest(raw))
    return entity


def load_note(path):
    raw = read_bytes(path)
    note = parse_note(screen(text_from(raw)), path.stem)
    note.update(path=str(path), sha256=digest(raw))
    return note


def references(text, *, strict=True):
    targets, unchecked = set(), False
    for match in WIKI.finditer(text):
        name = match[1].split("|", 1)[0].split("#", 1)[0]
        if not name:
            continue
        name = name.removesuffix(".md")
        if not SLUG.fullmatch(name):
            if strict:
                raise KbError("Entity wikilink must use a canonical slug.")
            unchecked = True
            continue
        targets.add(name)
    for match in MARKDOWN.finditer(text):
        target = match[1].strip().split(" ", 1)[0]
        if target.startswith("#"):
            continue
        target = target.split("#", 1)[0]
        if re.match(r"[A-Za-z][A-Za-z0-9+.-]*:", target):
            unchecked = True
            continue
        normalized = os.path.normpath(target)
        if normalized.startswith("../entities/"):
            normalized = normalized[len("../entities/"):]
        elif normalized.startswith("entities/"):
            normalized = normalized[len("entities/"):]
        if "/" not in normalized and normalized.endswith(".md"):
            if not SLUG.fullmatch(normalized[:-3]):
                if strict:
                    raise KbError("Entity Markdown link must use a canonical slug.")
                unchecked = True
                continue
            targets.add(normalized[:-3])
        else:
            unchecked = True
    return targets, unchecked


def notes(root, current_only=False):
    """The activity notes, newest first, each with its status in the current view (core.md)."""
    paths = note_paths(root)
    loaded, invalid = [], []
    for note_id, path in paths.items():
        try:
            loaded.append(load_note(path))
        except KbError as error:
            invalid.append({"id": note_id, "path": str(path), "status": "invalid", "detail": str(error)})
    later = {}
    for note in loaded:
        for key in ("supersedes", "retracts"):
            if key in note:
                later.setdefault(note[key], []).append((key, note["id"]))
    listed = []
    for note in loaded:
        replaced = later.get(note["id"], [])
        retracted = [by for key, by in replaced if key == "retracts"]
        superseded = [by for key, by in replaced if key == "supersedes"]
        # A retraction wins over a supersession; either way the note stays, as a tombstone.
        note["status"] = "retracted" if retracted else "superseded" if superseded else "current"
        if retracted or superseded:
            note["by"] = sorted(retracted or superseded)
        if not current_only or note["status"] == "current":
            listed.append(note)
    if not current_only:
        listed += invalid
    listed.sort(key=lambda note: note["id"], reverse=True)
    return {"notes": listed, "invalid": len(invalid), "files_examined": len(paths)}


def git(cwd, *arguments):
    return subprocess.run(
        ["git", "--no-optional-locks", "-c", "core.quotepath=off", *arguments],
        cwd=cwd, capture_output=True, text=True,
    )


def in_git(cwd):
    try:
        return git(cwd, "rev-parse", "--is-inside-work-tree").stdout.strip() == "true"
    except OSError:
        return False


def committed(path):
    """Whether a note is in its repo's HEAD, after which it never changes (append-only).

    Asked from the nearest folder that exists: `git rm` of a month's last note removes the folder too.
    """
    base = path.parent
    while not base.is_dir():
        base = base.parent
    if not in_git(base):
        return False
    return git(base, "cat-file", "-e", f"HEAD:./{path.relative_to(base).as_posix()}").returncode == 0


def changed_notes(root, since=None):
    """(changed, unchecked): committed notes whose bytes changed, in the working tree or index against
    HEAD, or in any commit of since..HEAD; and why append-only couldn't be checked, or None.

    Renames count as a deletion plus an addition. A .gitkeep isn't a note.
    """
    if not in_git(root):
        return [], "The store isn't in git; append-only unchecked."
    if git(root, "check-ignore", "-q", "activity").returncode == 0:
        # An ignored store has no history to guard (review P6).
        return [], "activity/ is gitignored; append-only unchecked."
    changed = []
    status = git(root, "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=no",
                 "--", "activity")
    if status.returncode:
        raise KbError("git status failed on activity/.")
    for entry in status.stdout.split("\0"):
        if not entry:
            continue
        code, name = entry[:2], entry[3:]
        # A staged new note (A, then anything in the working tree) was never committed: an addition,
        # the one change append-only allows (review P4).
        if not code.startswith("A") and not name.endswith(".gitkeep"):
            changed.append({"path": name, "change": code.strip()})
    if since:
        # Each commit in the range, not only its two ends, so a note added then changed inside it is
        # caught (review P5); a merge against each of its parents (-m), so a change made only in the
        # merge is caught too. A note one parent lacks shows as an addition there, which is allowed.
        commits = git(root, "rev-list", "--full-history", f"{since}..HEAD", "--", "activity")
        if commits.returncode:
            raise KbError("git rev-list failed; is --since a commit?")
        diffs = [(commit[:12], ["diff-tree", "-m", "--root", "--no-commit-id", commit])
                 for commit in commits.stdout.split()]
        # And the range's two ends, which also catch a change made only inside a merge commit.
        diffs.append((f"{since[:12]}..HEAD", ["diff", since, "HEAD"]))
        for label, command in diffs:
            tree = git(root, *command, "--no-renames", "-r", "--name-status", "-z", "--", "activity")
            if tree.returncode:
                raise KbError("git diff failed; is --since a commit?")
            fields = [field for field in tree.stdout.split("\0") if field]
            for code, name in zip(fields[::2], fields[1::2]):
                seen = any(entry["path"] == name for entry in changed)
                if code != "A" and not name.endswith(".gitkeep") and not seen:
                    changed.append({"path": name, "change": code, "commit": label})
    return changed, None


def check(root, affected=(), checked_notes=(), selected=None, stale_days=STALE_DAYS, since=None,
          today=None):
    """Concrete checks of affected entities and notes; fresh semantic validation still follows."""
    if not affected and not checked_notes:
        raise KbError("Check requires --entity or --note.")
    paths = entity_paths(root, selected)
    if any(slug(name) not in paths for name in affected):
        raise KbError("Check requires affected entities within approved scope.")
    loaded, issues, notes_out = {}, [], []

    def issue(name, code, detail):
        issues.append({"slug": name, "code": code, "detail": detail})

    def get(name):
        if name not in loaded:
            try:
                loaded[name] = load_entity(paths[name])
            except KbError as error:
                loaded[name] = None
                issue(name, "invalid-entity", str(error))
        return loaded[name]

    related = set(affected)
    for name in affected:
        entity = get(name)
        if not entity:
            continue
        try:
            targets, unchecked = references(entity["body"])
        except KbError as error:
            issue(name, "invalid-link", str(error))
            targets, unchecked = set(), False
        if unchecked:
            notes_out.append({"slug": name, "detail": "Original/external pointers were not followed."})
        for target in (targets | set(entity["part_of"])
                       | set(entity.get("parent_goals", [])) | set(entity.get("supports", []))):
            if target in paths:
                related.add(target)
            else:
                issue(name, "scope-gap" if selected else "missing-target",
                      "A required entity target is outside scope or missing; not opened.")
        bullets = [line.strip() for line in entity["body"].splitlines() if line.lstrip().startswith("- ")]
        if len(bullets) != len(set(bullets)):
            issue(name, "duplicate-bullet", "Equivalent literal bullet repeated.")
        lines = len(entity["body"].splitlines())
        if lines > (300 if entity["type"] in NARRATIVE_TYPES else 150):
            notes_out.append({"slug": name, "detail": "Consider a meaningful split; size is a heuristic."})

    incoming, members = set(), {}
    for name, path in paths.items():
        raw = screen(text_from(read_bytes(path)))
        targets, unchecked = references(raw, strict=False)
        if unchecked:
            notes_out.append({
                "slug": name,
                "detail": "Incoming discovery left original/external/malformed pointers unchecked.",
            })
        if targets & set(affected) and name not in affected:
            if get(name):
                incoming.add(name)
        try:
            for hub in parse_entity(raw, name)["part_of"]:
                members[hub] = members.get(hub, 0) + 1
        except KbError:
            pass
    related |= incoming
    visited = set()

    def membership(name, chain):
        if name in chain:
            issue(name, "membership-cycle", "Membership graph contains a cycle.")
            return
        if name in visited:
            return
        visited.add(name)
        entity = get(name)
        if not entity:
            return
        for target in entity["part_of"]:
            if target not in paths:
                issue(name, "scope-gap" if selected else "missing-membership",
                      "Membership target is outside scope or missing; not opened.")
                continue
            related.add(target)
            parent = get(target)
            if parent and not parent["hub"]:
                issue(name, "invalid-membership", "Membership target is not a qualifying hub.")
            membership(target, chain | {name})

    for name in list(related):
        membership(name, set())

    def goal_target(name):
        if name not in paths:
            raise KbError("Required goal target is outside approved scope or missing; not opened.")
        related.add(name)
        entity = get(name)
        if entity is None:
            raise KbError("Invalid goal relationship target.")
        return entity

    for name in list(related):
        entity = get(name)
        if entity and entity["type"] == "goal":
            try:
                goal_relationships(entity, goal_target)
            except KbError as error:
                issue(name, "invalid-goal-relationship", str(error))
    for name in sorted(related):
        entity = get(name)
        if not entity or name in affected:
            continue
        try:
            targets, _ = references(entity["body"])
        except KbError as error:
            issue(name, "invalid-link", str(error))
            continue
        for target in targets:
            if target not in paths:
                issue(name, "scope-gap" if selected else "missing-target",
                      "A related explanation has an unchecked/missing entity target.")

    # Hubs carry real summaries (decision 8): each affected hub, and the hubs of affected entities.
    hubs = {name for name in affected if loaded.get(name) and loaded[name]["hub"]}
    for name in affected:
        if loaded.get(name):
            hubs |= {hub for hub in loaded[name]["part_of"] if loaded.get(hub) and loaded[hub]["hub"]}
    for name in sorted(hubs):
        words, needed = opening_words(loaded[name]["body"]), opening_needed(members.get(name, 0))
        if words < needed:
            issue(name, "thin-hub-opening",
                  f"The opening has {words} prose words; {members.get(name, 0)} members need {needed}.")

    # A stale or missing verified date is listed, never failed (review S7).
    today = today or datetime.date.today()
    stale = []
    for name in sorted(related):
        entity = loaded.get(name)
        if not entity:
            continue
        if entity["verified"] is None:
            stale.append({"slug": name, "verified": None})
        elif (today - datetime.date.fromisoformat(entity["verified"])).days > stale_days:
            stale.append({"slug": name, "verified": entity["verified"]})

    note_ids = note_paths(root) if checked_notes else {}
    for note_id in checked_notes:
        if note_id not in note_ids:
            issue(note_id, "missing-note", "No such note in this store.")
            continue
        try:
            note = load_note(note_ids[note_id])
        except KbError as error:
            issue(note_id, "invalid-note", str(error))
            continue
        for target in note["entities"]:
            if target not in paths:
                issue(note_id, "scope-gap" if selected else "missing-target",
                      f"The note links [[{target}]], which is outside scope or missing.")
        for key in ("supersedes", "retracts"):
            if key in note and note[key] not in note_ids:
                issue(note_id, "missing-note", f"{key} names {note[key]}, which isn't in this store.")

    # Append-only (open D): no committed note's bytes change.
    activity = safe_path(Path(root) / "activity")
    changed, unchecked = changed_notes(root, since) if activity.is_dir() else ([], None)
    if unchecked:
        notes_out.append({"slug": "activity", "detail": unchecked})
    for entry in changed:
        issue(entry["path"], "changed-note", "A committed note changed: " + json.dumps(entry))

    return {
        "passed": not issues, "affected": sorted(set(affected)), "notes_checked": sorted(set(checked_notes)),
        "incoming_explanations": sorted(incoming),
        "packet": [
            {"slug": name, "path": str(paths[name]),
             "sha256": loaded[name]["sha256"] if loaded.get(name) else None}
            for name in sorted(related)
        ],
        "issues": issues, "notes": notes_out, "stale": stale, "stale_days": stale_days,
        "files_examined": len(paths),
        "limit": "Concrete structure only; fresh semantic validation still required.",
    }


def repository(start=None):
    start = safe_path(Path.cwd() if start is None else start)
    for directory in (start, *start.parents):
        marker = safe_path(directory / ".git")
        if marker.exists():
            if not marker.is_dir() and not marker.is_file():
                raise KbError("Git metadata must be a regular file or directory.")
            return directory
    return None


def binding_root(repo, binding):
    raw = read_bytes(binding)
    text = screen(text_from(raw))
    try:
        config = yaml.load(text, Loader=UniqueLoader)
    except (yaml.YAMLError, KbError):
        raise KbError("Invalid repository override YAML; content omitted.") from None
    if (
        not isinstance(config, dict) or set(config) != {"root"}
        or not isinstance(config["root"], str) or not config["root"].strip()
    ):
        raise KbError("Repository override requires exactly one nonempty string root.")
    relative = Path(config["root"])
    if relative.is_absolute() or relative == Path("."):
        raise KbError("Configured root must be a repository-relative subdirectory.")
    return safe_path(repo / relative), digest(raw)


def reject_legacy_binding(repo):
    if safe_path(repo / LEGACY_BINDING).exists():
        raise KbError(
            "Legacy .fd-kb.yaml found; explicitly rename it to .fd-docs.yaml "
            "and resolve any competing override before continuing."
        )


def holds_store(root):
    """A store is a folder holding both entities/ and inbox/ (open I)."""
    return all(not (root / name).is_symlink() and (root / name).is_dir() for name in ("entities", "inbox"))


def require_store(root):
    for folder in (root, root / "entities", root / "inbox"):
        if not safe_path(folder).is_dir():
            raise KbError("Selected store is missing or uninitialized; init it on request. No fallback.")


def home_root(home_file):
    """The home repo's docs/, from the agent's home file ({"home": "<absolute path>"})."""
    if home_file is None:
        raise KbError("No store in this repo, and no home file to find the home's; pass --root.")
    raw = read_bytes(home_file)
    try:
        data = json.loads(text_from(raw))
    except ValueError:
        raise KbError("The home file isn't JSON.") from None
    home = data.get("home") if isinstance(data, dict) else None
    if not isinstance(home, str) or not Path(home).expanduser().is_absolute():
        raise KbError('The home file needs an absolute "home" path.')
    return safe_path(Path(home).expanduser() / "docs")


def choose_root(root=None, home_file=None):
    """(root, how) by decision 11: explicit, else this repo's store, else the home's. Never creates one."""
    if root is not None:
        root = safe_path(root)
        require_store(root)
        return root, "explicit"
    repo = repository()
    if repo is not None:
        reject_legacy_binding(repo)
        binding = safe_path(repo / BINDING)
        if binding.exists():
            # A repo's store config is an explicit root: it never falls through to the home.
            configured, _ = binding_root(repo, binding)
            require_store(configured)
            return configured, "config"
        docs = safe_path(repo / "docs")
        if holds_store(docs):
            return docs, "repo"
    home = home_root(home_file)
    require_store(home)
    return home, "home"


def resolve_root(root=None, home_file=None):
    return choose_root(root, home_file)[0]


def init_root(root=None):
    """init's root: explicit, else this repo's config or docs/. Never the home by fallback."""
    if root is not None:
        return safe_path(root)
    repo = repository()
    if repo is None:
        raise KbError("Outside a git repo, init needs an explicit --root.")
    reject_legacy_binding(repo)
    binding = safe_path(repo / BINDING)
    if binding.exists():
        return binding_root(repo, binding)[0]
    return safe_path(repo / "docs")


def init(root=None):
    root = init_root(root)
    if not root.parent.is_dir():
        raise KbError("The explicitly approved parent directory must already exist.")
    if root.exists() and not root.is_dir():
        raise KbError("Init root must be a directory; nothing overwritten.")
    repo = repository(root)
    binding = safe_path(repo / BINDING) if repo is not None else None
    binding_hash = None
    if repo is not None:
        reject_legacy_binding(repo)
        if root == repo:
            raise KbError("Init requires a repository subdirectory, not the repository root.")
        if binding.exists():
            configured, binding_hash = binding_root(repo, binding)
            if configured != root:
                raise KbError("Repository override selects a different root; nothing changed.")

    targets = [safe_path(root / name) for name in FOLDERS]
    present = set()

    def valid_target(path):
        safe_path(path)
        return path.is_dir()

    for path in targets:
        if path.exists():
            if not valid_target(path):
                raise KbError("Existing scaffold path has an incompatible type; nothing overwritten.")
            present.add(path)

    def binding_freshness():
        if binding is None:
            return
        reject_legacy_binding(repo)
        safe_path(binding)
        if binding_hash is None:
            if binding.exists():
                raise KbError("Repository override concurrently created; inspect partial delivery.")
        elif digest(read_bytes(binding)) != binding_hash:
            raise KbError("Repository override drift; inspect partial delivery.")

    created = []
    unchanged = []
    binding_freshness()
    safe_path(root)
    if not root.exists():
        root.mkdir()
        created.append(str(root))
    else:
        unchanged.append(str(root))
    for path in targets:
        binding_freshness()
        safe_path(path)
        if path in present:
            if not valid_target(path):
                raise KbError("Existing scaffold path changed; inspect partial delivery.")
            unchanged.append(str(path))
        else:
            path.mkdir()
            # So git tracks the store before it holds a note (step 7).
            with (path / ".gitkeep").open("xb"):
                pass
            created.append(str(path))
    require_store(root)
    binding_freshness()
    if binding is not None and binding_hash is None and root != repo / "docs":
        with binding.open("xb") as stream:
            stream.write(yaml.safe_dump({"root": root.relative_to(repo).as_posix()}).encode("utf-8"))
        created.append(str(binding))
    elif binding_hash is not None:
        unchanged.append(str(binding))
    return {
        "root": str(root), "created": created, "unchanged": unchanged,
        "remembered": binding_hash is not None or (binding is not None and str(binding) in created),
    }


def guard_pair(value):
    try:
        name, expected = value.rsplit("=", 1)
    except ValueError:
        raise KbError("Freshness guard must be path-or-slug=sha256.") from None
    if not name or not SHA.fullmatch(expected):
        raise KbError("Freshness guard requires a SHA-256 value.")
    return name, expected


def publish(target, raw, expected, freshness):
    """Write raw to target: a new file never replaces one made meanwhile; an update replaces atomically."""
    fd, temporary = tempfile.mkstemp(prefix=TEMP_PREFIX, dir=target.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(raw)
            stream.flush()
            os.fsync(stream.fileno())
        freshness()
        if expected == "absent":
            # A hard link publishes without replacing a concurrently created target.
            os.link(temporary, target, follow_symlinks=False)
        else:
            os.replace(temporary, target)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def save(root, name, draft, draft_hash, expected, sources=(), watches=()):
    name = slug(name)
    root = safe_path(root)
    folder = safe_path(root / "entities")
    if not folder.is_dir() or not SHA.fullmatch(draft_hash):
        raise KbError("Save requires initialized entities and a draft hash.")
    target = safe_path(folder / f"{name}.md")
    draft = safe_path(draft)
    if draft.suffix != ".md" or draft == target:
        raise KbError("Save requires a separate approved Markdown draft.")
    raw = read_bytes(draft)
    if digest(raw) != draft_hash:
        raise KbError("Draft drift; nothing saved.")
    entity = parse_entity(screen(text_from(raw)), name)
    for parent in entity["part_of"]:
        if not load_entity(folder / f"{parent}.md")["hub"]:
            raise KbError("Membership target is not a real hub; nothing saved.")
    if expected != "absent" and not SHA.fullmatch(expected):
        raise KbError("Expected destination must be absent or a SHA-256.")
    watched = dict(guard_pair(value) for value in watches)

    def goal_target(subject):
        if subject == name:
            return entity
        if subject not in watched:
            raise KbError("Goal relationship target requires an approved exact watch; not opened.")
        result = load_entity(folder / f"{slug(subject)}.md")
        if result["sha256"] != watched[subject]:
            raise KbError("Goal relationship target drift; nothing saved.")
        return result

    goal_relationships(entity, goal_target)

    def freshness():
        safe_path(target)
        if expected == "absent":
            if target.exists():
                raise KbError("Destination concurrently created; nothing saved.")
        elif not target.exists() or digest(read_bytes(target)) != expected:
            raise KbError("Destination drift; nothing saved.")
        if digest(read_bytes(draft)) != draft_hash:
            raise KbError("Draft drift; nothing saved.")
        for value in sources:
            path, sha = guard_pair(value)
            if extract(path)["sha256"] != sha:
                raise KbError("Source drift; nothing saved.")
        for value in watches:
            subject, sha = guard_pair(value)
            path = folder / f"{slug(subject)}.md"
            if digest(read_bytes(path)) != sha:
                raise KbError("Consulted entity drift; nothing saved.")

    freshness()
    publish(target, raw, expected, freshness)
    return {"saved": str(target), "sha256": digest(raw),
            "limit": "Single-file save; no multi-file transaction or editor lock."}


def write_note(root, note_id, draft, draft_hash, expected="absent", sources=()):
    """Write one activity note. A new id never replaces anything; a rewrite is of an uncommitted note only."""
    root = safe_path(root)
    if not NOTE_ID.fullmatch(note_id) or not SHA.fullmatch(draft_hash):
        raise KbError("A note write needs an id (YYYY-MM-DD-<slug>) and the draft's hash.")
    draft = safe_path(draft)
    raw = read_bytes(draft)
    if digest(raw) != draft_hash:
        raise KbError("Draft drift; nothing saved.")
    note = parse_note(screen(text_from(raw)), note_id)
    entities = entity_paths(root)
    missing = [name for name in note["entities"] if name not in entities]
    if missing:
        raise KbError("The note links entities this store lacks: " + ", ".join(missing) + ".")
    existing = note_paths(root)
    for key in ("supersedes", "retracts"):
        if key in note and note[key] not in existing:
            raise KbError(f"{key} names a note this store lacks.")
    month = safe_path(root / "activity" / note["month"])
    target = safe_path(month / f"{note_id}.md")
    if draft == target:
        raise KbError("A note write needs a separate draft.")
    if expected == "absent":
        # A committed note gone from the working tree is still the store's: never re-create it (review P3).
        if note_id in existing or target.exists() or committed(target):
            raise KbError("That note id already exists in this store; nothing saved.")
    elif not SHA.fullmatch(expected):
        raise KbError("Expected must be absent or the note's current SHA-256.")
    elif committed(target):
        raise KbError("That note is committed and append-only: write a superseding note instead.")

    def freshness():
        safe_path(target)
        if expected == "absent":
            if target.exists():
                raise KbError("Note concurrently created; nothing saved.")
        elif not target.exists() or digest(read_bytes(target)) != expected:
            raise KbError("Note drift; nothing saved.")
        if digest(read_bytes(draft)) != draft_hash:
            raise KbError("Draft drift; nothing saved.")
        for value in sources:
            path, sha = guard_pair(value)
            if extract(path)["sha256"] != sha:
                raise KbError("Source drift; nothing saved.")

    freshness()
    if not month.exists():
        month.mkdir()
    elif not month.is_dir():
        raise KbError("The month's path isn't a folder.")
    publish(target, raw, expected, freshness)
    return {"saved": str(target), "id": note_id, "sha256": digest(raw)}


def parser():
    main = argparse.ArgumentParser(description=__doc__)
    commands = main.add_subparsers(dest="command", required=True)
    command = commands.add_parser("extract")
    command.add_argument("--source", required=True)
    command = commands.add_parser("init")
    command.add_argument("--root")

    def store(name):
        command = commands.add_parser(name)
        command.add_argument("--root")
        command.add_argument("--home-file", required=True,
                             help="the agent's home file, naming the home repo whose docs/ is the fallback")
        return command

    store("root")
    command = store("intake")
    command.add_argument("--file", required=True)
    command.add_argument("--handoff-bundle", help="the ops-ingest-handoff folder; default: this skill's sibling")
    command = store("check")
    command.add_argument("--allow", action="append", help="exact approved entity slug; repeatable")
    command.add_argument("--entity", action="append", default=[])
    command.add_argument("--note", action="append", default=[])
    command.add_argument("--stale-days", type=int, default=STALE_DAYS)
    command.add_argument("--since", help="also check that since..HEAD only added notes")
    command = store("save")
    command.add_argument("--entity", required=True)
    command.add_argument("--draft", required=True)
    command.add_argument("--draft-sha256", required=True)
    command.add_argument("--expected", required=True)
    command.add_argument("--source", action="append", default=[])
    command.add_argument("--watch", action="append", default=[])
    command = store("note")
    command.add_argument("--id", required=True)
    command.add_argument("--draft", required=True)
    command.add_argument("--draft-sha256", required=True)
    command.add_argument("--expected", default="absent")
    command.add_argument("--source", action="append", default=[])
    command = store("notes")
    command.add_argument("--current", action="store_true", help="only notes nothing supersedes or retracts")
    return main


def main():
    args = parser().parse_args()
    try:
        if args.command == "extract":
            result = extract(args.source)
        elif args.command == "init":
            result = init(args.root)
        else:
            root, how = choose_root(args.root, args.home_file)
            if args.command == "root":
                result = {}
            elif args.command == "intake":
                result = intake(root, args.file, args.handoff_bundle)
            elif args.command == "save":
                result = save(root, args.entity, args.draft, args.draft_sha256,
                              args.expected, args.source, args.watch)
            elif args.command == "note":
                result = write_note(root, args.id, args.draft, args.draft_sha256, args.expected, args.source)
            elif args.command == "notes":
                result = notes(root, args.current)
            else:
                result = check(root, args.entity, args.note, args.allow, args.stale_days, args.since)
            # Every reply names the store used (decision 11).
            result = {"root": str(root), "chosen_by": how, **result}
    except KbError as error:
        print(json.dumps({"error": str(error), "complete": False, **error.details}), file=sys.stderr)
        return 1
    except OSError as error:
        print(json.dumps({"error": f"Filesystem failure (errno {error.errno}); inspect partial delivery.",
                          "complete": False}), file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 2 if args.command == "check" and not result["passed"] else 0


if __name__ == "__main__":
    sys.exit(main())
