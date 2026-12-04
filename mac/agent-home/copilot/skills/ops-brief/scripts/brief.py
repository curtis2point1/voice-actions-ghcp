"""ops-brief's helper: check a brief's output path, and write a composed brief there whole.

  brief.py check --root <store> --out <brief.md>
  brief.py write --root <store> --out <brief.md> --draft <draft.md>

The session reads the store itself, through the core's retrieval protocol; this helper only guards the
write. The path must be absolute, end in .md, and resolve outside the store's four folders, any other
store's, and any .claude, .github or .copilot folder, so a brief is never read back as knowledge (the core's
"Projections") or as instructions. An existing file there is replaced only when its
front matter says ops-brief wrote it, and only its front matter is read: a brief is regenerated, never
reconciled. `write` also checks the draft's form and that each [[link]] names an entity or note in the
store, and lists cited notes that a later note supersedes or retracts. Standard library only; every reply
is JSON, and exit 1 is a refusal with nothing written.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile

STORE_FOLDERS = ("entities", "activity", "inbox", "archive")
# Folders agents load as instructions: a brief written there would be read as guidance, not as an output.
AGENT_FOLDERS = (".claude", ".github", ".copilot")
MARKER = "generator: ops-brief"
SECTIONS = ["Purpose and scope", "Decisions", "Participating entities", "Dependencies",
            "Current coordination", "Rests on"]
LINK = re.compile(r"\[\[([^\]|#]+)(?:[|#][^\]]*)?\]\]")
REPLACES = re.compile(r"""^(supersedes|retracts):\s*["']?([^"'\s]+)["']?\s*$""")
FRONT_MATTER_LINES = 40


class BriefError(Exception):
    pass


def store_root(root):
    path = Path(root)
    if not path.is_absolute():
        raise BriefError(f"--root must be absolute: {root}")
    real = Path(os.path.realpath(path))
    if not all((real / folder).is_dir() for folder in ("entities", "inbox")):
        raise BriefError(f"{root} is not a store: it needs entities/ and inbox/.")
    return real


def front_matter(path):
    """The lines between the opening and closing ---, at most FRONT_MATTER_LINES of them, or None."""
    lines = []
    with open(path, encoding="utf-8", errors="replace") as handle:
        if handle.readline().rstrip("\n") != "---":
            return None
        for _ in range(FRONT_MATTER_LINES):
            line = handle.readline()
            if not line:
                return None
            if line.rstrip("\n") == "---":
                return lines
            lines.append(line.rstrip("\n"))
    return None


def target(root, out):
    """The resolved output path and whether it exists; refuses any path the brief may not take."""
    path = Path(out)
    if not path.is_absolute():
        raise BriefError(f"--out must be absolute: {out}")
    if ".." in path.parts:
        raise BriefError(f"--out may not hold '..': {out}")
    if path.suffix != ".md":
        raise BriefError(f"--out must be a .md file: {out}")
    if path.is_symlink():
        raise BriefError(f"--out is a symlink; a brief is written only to a plain file: {out}")
    parent = Path(os.path.realpath(path.parent))
    if not parent.is_dir():
        raise BriefError(f"--out's folder doesn't exist: {path.parent}")
    resolved = parent / path.name
    # Each folder above the output, compared by identity, not text: realpath keeps the case it was given, and
    # a case-insensitive volume (macOS's default) reaches entities/ as ENTITIES/ too (the step 6 review).
    folders = [root / name for name in STORE_FOLDERS if (root / name).is_dir()]
    for above in (parent, *parent.parents):
        for folder in folders:
            if os.path.samefile(above, folder):
                raise BriefError(f"--out is inside the store's {folder.name}/: a brief stays outside the store's "
                                 "folders.")
        if above.name.lower() in STORE_FOLDERS and all((above.parent / name).is_dir() for name in ("entities",
                                                                                                   "inbox")):
            raise BriefError(f"--out is inside another store's {above.name}/: a brief stays outside every store.")
        if above.name.lower() in AGENT_FOLDERS:
            raise BriefError(f"--out is inside {above.name}/, which agents load as instructions.")
    if resolved.exists():
        if not resolved.is_file():
            raise BriefError(f"--out is not a file: {resolved}")
        matter = front_matter(resolved)
        if matter is None or MARKER not in matter:
            raise BriefError(f"{resolved} exists and isn't a brief ops-brief wrote; it won't be replaced.")
    return resolved, resolved.exists()


def check(args):
    root = store_root(args.root)
    resolved, exists = target(root, args.out)
    return {"action": "check", "root": str(root), "out": str(resolved),
            "run": "regenerate" if exists else "create"}


def stored_ids(root):
    """Entity slugs, note ids, and each note id's replacement (from supersedes and retracts lines)."""
    slugs = {path.stem for path in (root / "entities").glob("*.md") if path.is_file()}
    notes, replaced = set(), {}
    activity = root / "activity"
    for path in sorted(activity.glob("*/*.md")) if activity.is_dir() else []:
        if not path.is_file():
            continue
        notes.add(path.stem)
        for line in front_matter(path) or []:
            match = REPLACES.match(line)
            if match:
                replaced.setdefault(match[2], []).append({match[1]: path.stem})
    return slugs, notes, replaced


def draft_problems(text, root, slugs):
    if not text.startswith("---\n") or "\n---\n" not in text:
        return ["the draft starts with front matter between --- lines"]
    matter = text.split("\n---\n", 1)[0].splitlines()[1:]
    fields = dict(line.split(": ", 1) for line in matter if ": " in line)
    problems = []
    if fields.get("generator") != "ops-brief":
        problems.append("front matter needs 'generator: ops-brief'")
    if fields.get("store") != str(root):
        problems.append(f"front matter needs 'store: {root}'")
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", fields.get("generated", "")):
        problems.append("front matter needs 'generated: YYYY-MM-DD'")
    if fields.get("subject") not in slugs:
        problems.append("front matter needs 'subject: <slug>', an entity in the store")
    headings = re.findall(r"^## (.+?)\s*$", text, re.M)
    if headings != SECTIONS:
        problems.append(f"the sections must be exactly, in order: {', '.join(SECTIONS)}")
    return problems


def write(args):
    root = store_root(args.root)
    resolved, exists = target(root, args.out)
    draft = Path(args.draft)
    if draft.is_symlink() or not draft.is_file():
        raise BriefError(f"--draft must be a plain file: {args.draft}")
    text = draft.read_text(encoding="utf-8")
    slugs, notes, replaced = stored_ids(root)
    problems = draft_problems(text, root, slugs)
    links = sorted(set(LINK.findall(text)))
    unknown = [link for link in links if link not in slugs and link not in notes]
    if unknown:
        problems.append("links that name no entity or note in the store: " + ", ".join(unknown))
    if problems:
        raise BriefError("draft refused: " + "; ".join(problems))
    raw = text.encode("utf-8")
    handle, temporary = tempfile.mkstemp(dir=resolved.parent, prefix=".ops-brief-", suffix=".md")
    try:
        with os.fdopen(handle, "wb") as stream:
            stream.write(raw)
        target(root, str(resolved))  # unchanged since the first check: still a path this brief may take
        os.replace(temporary, resolved)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise
    cited_notes = [link for link in links if link in notes]
    return {"action": "write", "root": str(root), "out": str(resolved),
            "run": "regenerated" if exists else "created", "sha256": hashlib.sha256(raw).hexdigest(),
            "words": len(text.split()), "entities": [link for link in links if link in slugs],
            "notes": cited_notes,
            "replaced_notes_cited": {note: replaced[note] for note in cited_notes if note in replaced}}


def parser():
    top = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    actions = top.add_subparsers(dest="action", required=True)
    for name in ("check", "write"):
        sub = actions.add_parser(name)
        sub.add_argument("--root", required=True)
        sub.add_argument("--out", required=True)
        if name == "write":
            sub.add_argument("--draft", required=True)
    return top


def main():
    args = parser().parse_args()
    try:
        result = check(args) if args.action == "check" else write(args)
    except (BriefError, OSError, UnicodeDecodeError) as error:
        message = str(error) if isinstance(error, BriefError) else f"{type(error).__name__}; nothing written."
        print(json.dumps({"action": args.action, "error": message}), file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
