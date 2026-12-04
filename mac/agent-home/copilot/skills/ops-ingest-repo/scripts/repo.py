"""ops-ingest-repo's helper: plan one run over a repo boundary from its ledger, and record it after publish.

  repo.py plan   --repo <checkout> --repository <id> --scope <name> --path <path>... --store <root>
                 --ledger <file> [--new-ledger] [--revision <rev>] [--from <rev>]
                 [--github <owner/name> | --no-prs] [--gh <command>] --out <plan.json>
  repo.py record --plan <plan.json> --publish-result <result.json> [--unreviewed <path>]...

It reads git objects and gh's JSON only: it never runs, imports or sources the repo's code, never reads a
store's four folders, and never writes a store. Standard library only: run it with python -I from a folder
outside the checkout, so nothing there is imported. Every reply is JSON; exit 1 is a refusal with nothing
written. A scope's watermark is its last recorded revision: commits and merged PRs are chosen by the range
from it to the new revision.
"""

import argparse
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import tempfile

CONTRACT = "ops-ingest-repo-v1"
STORE_FOLDERS = ("entities", "activity", "inbox", "archive")
# Named like a secret: never read, only counted (the core's boundaries; the seed's baseline).
SECRET_NAME = re.compile(
    r"(^|/)(\.env(\.[^/]*)?|[^/]*\.(pem|key|p12|pfx|jks|keystore)|id_(rsa|dsa|ecdsa|ed25519)(\.pub)?"
    r"|credentials(\.[^/]*)?|secrets?(\.[^/]*)?|\.netrc|\.npmrc|\.pypirc)$", re.I)
# The names the plan may give the session, which puts them, single-quoted, into git commands: no shell
# characters, quotes or newlines, and no part starting with "-". Any other name is counted, never named
# (the step 5 re-review: a file named `app/$(touch x).py`).
SAFE_PATH = re.compile(r"(?!-)[\w.@+=,-]+(?:/(?!-)[\w.@+=,-]+)*")
# A commit that names a merged PR: GitHub's merge subject, or a squash's trailing "(#N)".
PR_SUBJECT = re.compile(r"^Merge pull request #(\d+)\b|\(#(\d+)\)$")
# A subject's topic, such as "Mac" in "Mac: the export ...": commits landed without a PR or an Item
# trailer group by topic and day (open B), never one per commit.
TOPIC = re.compile(r"^([A-Za-z][\w.-]*(?: [\w.-]+){0,2}): \S")
MAX_BYTES = 1_000_000
PR_LIMIT = 500
PR_LIST_FIELDS = "number,mergedAt,mergeCommit"
PR_VIEW_FIELDS = "number,title,body,url,mergedAt,mergeCommit,commits,comments,reviews"
SHA = re.compile(r"[0-9a-f]{40}")
# The handoff helper's name rule, since the handoff's file name is built from both names.
NAME = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")
PLAN_KEYS = {"contract", "repository", "scope", "repo", "store", "boundary", "revision", "start", "files",
             "review", "removed", "unchanged", "excluded", "groups", "prs", "stores", "nothing_new",
             "ledger", "ledger_token"}
BASELINE_KEYS = {"store", "boundary", "revision", "files", "publication", "processed_at_utc"}


class RepoError(Exception):
    pass


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def safe(path, parent=True):
    """An absolute path with no symlink in it, whose parent exists (unless parent is False)."""
    path = Path(path).expanduser()
    if ".." in path.parts:
        raise RepoError("A path with .. is refused.")
    path = path.absolute()
    for part in (*reversed(path.parents), path):
        if part.is_symlink():
            raise RepoError("A path through a symlink is refused.")
    if parent and not path.parent.is_dir():
        raise RepoError("A path's folder must exist.")
    return path


def inside(path, folder):
    return path == folder or folder in path.parents


def git(repo, *arguments, text=True):
    process = subprocess.run(["git", "--no-optional-locks", "-c", "core.quotepath=off", *arguments],
                             cwd=repo, capture_output=True, text=text)
    if process.returncode:
        raise RepoError(f"git {arguments[0]} failed (exit {process.returncode}).")
    return process.stdout


def boundary_path(value):
    """A repo-relative path, file or folder, taken literally: no globs or pathspec magic."""
    value = value.strip().rstrip("/")
    if (not value or value.startswith(("/", ":")) or re.search(r"[*?\[\]\\]", value)
            or any(part in ("", ".", "..") for part in value.split("/")) or not SAFE_PATH.fullmatch(value)):
        raise RepoError("A boundary path must be repo-relative and literal, without globs or `..`.")
    return value


def within(path, prefixes):
    return any(path == prefix or path.startswith(prefix + "/") for prefix in prefixes)


def store_prefixes(repo, store):
    """The store folders inside the repo, which a connector never reads (the core's Connectors)."""
    prefixes = []
    candidates = [store]
    docs = repo / "docs"
    if (docs / "entities").is_dir() and (docs / "inbox").is_dir():
        candidates.append(docs)
    for root in candidates:
        if inside(root, repo):
            for folder in STORE_FOLDERS:
                relative = (root / folder).relative_to(repo).as_posix()
                if relative not in prefixes:
                    prefixes.append(relative)
    return prefixes


def inventory(repo, revision, boundary, excluded):
    """(files, counts): each eligible blob's SHA-256 at the revision; the rest counted by kind, unnamed."""
    listing = git(repo, "ls-tree", "-r", "-z", "--full-tree", revision, "--", *boundary)
    files, counts, seen = {}, {}, set()

    def skip(kind):
        counts[kind] = counts.get(kind, 0) + 1

    for entry in filter(None, listing.split("\0")):
        meta, path = entry.split("\t", 1)
        mode, _, oid = meta.split()
        seen.update(prefix for prefix in boundary if within(path, [prefix]))
        if within(path, excluded):
            skip("store")
        elif not SAFE_PATH.fullmatch(path):
            skip("unsafe-name")
        elif mode == "120000":
            skip("symlink")
        elif mode == "160000":
            skip("submodule")
        elif SECRET_NAME.search(path):
            skip("secret-like")
        elif int(git(repo, "cat-file", "-s", oid)) > MAX_BYTES:
            skip("large")
        else:
            raw = git(repo, "cat-file", "blob", oid, text=False)
            if b"\0" in raw[:8000]:
                skip("binary")
            else:
                files[path] = digest(raw)
    missing = [prefix for prefix in boundary if prefix not in seen]
    if missing:
        raise RepoError("A boundary path matches nothing at the revision: " + ", ".join(missing) + ".")
    return files, counts


def commits(repo, start, revision, boundary, excluded):
    """The non-merge commits of start..revision that touch the boundary, oldest first."""
    span = f"{start}..{revision}" if start else revision
    output = git(repo, "log", "--no-merges", "-z", "--reverse",
                 "--format=%H%x1f%aI%x1f%s%x1f%(trailers:key=Item,valueonly,separator=%x2C,unfold)",
                 span, "--", *boundary, *(f":(exclude){prefix}" for prefix in excluded))
    found = []
    for record in filter(None, output.split("\0")):
        oid, date, subject, item = record.strip("\n").split("\x1f")
        found.append({"oid": oid, "date": date, "subject": subject, "item": item.strip()})
    return found


def ancestor(repo, oid, revision):
    if not isinstance(oid, str) or not SHA.fullmatch(oid):
        return False
    return subprocess.run(["git", "merge-base", "--is-ancestor", oid, revision],
                          cwd=repo, capture_output=True).returncode == 0


def instant(value):
    moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if moment.tzinfo is None:
        raise RepoError("A time needs its offset.")
    return moment.astimezone(timezone.utc)


def gh_json(gh, repo, github, *arguments):
    """gh's JSON, or a refusal: a run that can't read the PRs would file their commits as other chunks,
    which a later run with the PRs would file again. A repo without GitHub runs with --no-prs."""
    command = [gh, *arguments, *(["--repo", github] if github else [])]
    try:
        process = subprocess.run(command, cwd=repo, capture_output=True, text=True)
    except OSError:
        raise RepoError("gh isn't available; for a repo without GitHub, pass --no-prs.") from None
    if process.returncode:
        reason = (process.stderr.strip().splitlines() or [""])[0][:200]
        raise RepoError(f"gh {arguments[1]} failed (exit {process.returncode}): {reason} "
                        "For a repo without GitHub, pass --no-prs.")
    try:
        return json.loads(process.stdout)
    except ValueError:
        raise RepoError(f"gh {arguments[1]} printed no JSON.") from None


def touched(repo, oid, boundary, excluded, known, merge=False):
    """(paths, other): what a commit changed inside the boundary, outside the store's folders, that the
    plan may name (a file eligible at the revision, or one the scope recorded and lost); and how many
    other paths, never named. A merge is compared with its first parent: all its PR brought in."""
    span = [f"{oid}^1", oid] if merge else ["--root", oid]
    output = git(repo, "diff-tree", "--no-commit-id", "--no-renames", "-r", "--name-only", "-z", *span,
                 "--", *boundary, *(f":(exclude){prefix}" for prefix in excluded))
    changed = [path for path in output.split("\0") if path]
    return sorted(path for path in changed if path in known), sum(path not in known for path in changed)


def pull_requests(repo, gh, github, start, revision, boundary, excluded, known):
    """The merged PRs whose merge commit is in start..revision and changed the boundary, each read with
    gh pr view. Chosen by the commit range, never by merge time, so a rerun of a range reads none again
    and a merge that reaches the revision late is still read (the step 5 review). gh's list is bounded
    by the range's oldest commit time, a merge commit's time being its merge time, less a day."""
    arguments = ["pr", "list", "--state", "merged", "--limit", str(PR_LIMIT), "--json", PR_LIST_FIELDS]
    if start:
        times = git(repo, "log", "--format=%cI", f"{start}..{revision}").split()
        if not times:
            return {"status": "read", "listed": 0, "prs": []}
        floor = min(instant(value) for value in times) - timedelta(days=1)
        arguments += ["--search", f"merged:>={floor.date().isoformat()}"]
    listed = gh_json(gh, repo, github, *arguments)
    if len(listed) >= PR_LIMIT:
        raise RepoError(f"gh listed {PR_LIMIT} merged PRs, its limit: some may be missing. Plan a shorter "
                        "range (--from, or a scope's earlier run).")
    # gh's search index can lag a fresh merge: a mainline commit in the range that names a PR the list
    # lacks, and changes the boundary, stops the plan rather than filing that PR's work as other chunks.
    numbers = {pr["number"] for pr in listed}
    span = f"{start}..{revision}" if start else revision
    for line in git(repo, "log", "--first-parent", "--format=%H%x1f%P%x1f%s", span).splitlines():
        oid, parents, subject = line.split("\x1f", 2)
        named = PR_SUBJECT.search(subject)
        if not named or int(named[1] or named[2]) in numbers:
            continue
        if any(touched(repo, oid, boundary, excluded, known, merge=bool(parents))):
            raise RepoError(f"Commit {oid[:12]} names PR #{named[1] or named[2]}, which gh's list lacks: its "
                            "search may lag a fresh merge, so plan again shortly. A repo whose subjects "
                            "number something else runs with --no-prs.")
    chosen = []
    for pr in sorted(listed, key=lambda pr: instant(pr["mergedAt"])):
        oid = (pr.get("mergeCommit") or {}).get("oid")
        if not ancestor(repo, oid, revision) or (start and ancestor(repo, oid, start)):
            continue
        parents = git(repo, "rev-list", "--parents", "-n", "1", oid).split()[1:]
        paths, other = touched(repo, oid, boundary, excluded, known, merge=bool(parents))
        if not paths and not other:
            continue
        view = gh_json(gh, repo, github, "pr", "view", str(pr["number"]), "--json", PR_VIEW_FIELDS)
        # Authors are left out: the handoff needs what was decided, not who typed it.
        chosen.append({
            "number": view["number"], "title": view.get("title", ""), "url": view.get("url", ""),
            "mergedAt": view["mergedAt"], "mergeCommit": (view.get("mergeCommit") or {}).get("oid"),
            "body": view.get("body") or "",
            "commits": [{"oid": c["oid"], "headline": c.get("messageHeadline", ""),
                         "date": c.get("authoredDate", "")} for c in view.get("commits") or []],
            "comments": [{"body": c.get("body", ""), "date": c.get("createdAt", "")}
                         for c in view.get("comments") or []],
            "reviews": [{"state": r.get("state", ""), "body": r.get("body", ""), "date": r.get("submittedAt", "")}
                        for r in view.get("reviews") or []],
            "paths": paths, "other": other,
        })
    return {"status": "read", "listed": len(listed), "prs": chosen}


def span(repository, found):
    """The chunk's commits by name: git's a..b would leave out a, and a chunk's commits needn't be
    contiguous (an Item's interleave with others)."""
    return f"{repository} " + ", ".join(commit["oid"][:12] for commit in found)


def group(repository, found, prs):
    """Candidate chunks of work (open B): one per merged PR; else per Item trailer; else per subject topic
    and day; else per commit. The session may merge or split them before writing occurrences."""
    owner = {}
    for pr in prs:
        for oid in [pr["mergeCommit"], *(commit["oid"] for commit in pr["commits"])]:
            owner[oid] = pr["number"]
    groups = {f"pr:{pr['number']}": {"kind": "pr", "label": pr["title"], "pr": pr["number"],
                                     "paths": pr["paths"], "other": pr["other"], "commits": []}
              for pr in prs}
    for commit in found:
        topic = TOPIC.match(commit["subject"])
        if commit["oid"] in owner:
            key = f"pr:{owner[commit['oid']]}"
        elif commit["item"]:
            key = f"item:{commit['item']}"
            groups.setdefault(key, {"kind": "item", "label": commit["item"], "commits": []})
        elif topic:
            key = f"topic:{topic.group(1)}:{commit['date'][:10]}"
            groups.setdefault(key, {"kind": "topic", "label": topic.group(1), "commits": []})
        else:
            key = f"commit:{commit['oid'][:12]}"
            groups.setdefault(key, {"kind": "commit", "label": commit["subject"], "commits": []})
        groups[key]["commits"].append({key: commit[key] for key in ("oid", "date", "subject", "paths", "other")})
    merged = {pr["number"]: pr["mergedAt"] for pr in prs}
    listed = []
    for key, chunk in groups.items():
        if chunk["kind"] == "pr":
            chunk["date"] = instant(merged[chunk["pr"]]).date().isoformat()
            chunk["source"] = f"{repository} PR #{chunk['pr']}"
        else:
            chunk["date"] = chunk["commits"][-1]["date"][:10]
            chunk["source"] = span(repository, chunk["commits"])
            if chunk["kind"] == "item":
                chunk["source"] += f" (Item: {chunk['label']})"
        listed.append({"key": key, **chunk})
    return sorted(listed, key=lambda chunk: (chunk["date"], chunk["key"]))


def load_ledger(path, repository):
    """(value, token): the ledger and its SHA-256, or None and "absent"."""
    try:
        raw = path.read_bytes()
    except FileNotFoundError:
        return None, "absent"
    try:
        value = json.loads(raw)
    except ValueError:
        raise RepoError("The ledger isn't JSON; reconcile it by hand.") from None
    if (not isinstance(value, dict) or set(value) != {"contract", "repository", "scopes"}
            or value["contract"] != CONTRACT or not isinstance(value["scopes"], dict)):
        raise RepoError("The ledger's shape is wrong; reconcile it by hand.")
    if value["repository"] != repository:
        raise RepoError("The ledger belongs to another repository.")
    for baseline in value["scopes"].values():
        if not isinstance(baseline, dict) or set(baseline) != BASELINE_KEYS or not SHA.fullmatch(
                str(baseline["revision"])):
            raise RepoError("A ledger scope's shape is wrong; reconcile it by hand.")
    return value, digest(raw)


def plan(args):
    for value in (args.repository, args.scope):
        if not NAME.fullmatch(value):
            raise RepoError("--repository and --scope are lowercase words joined by hyphens.")
    repo = safe(args.repo)
    if git(repo, "rev-parse", "--show-toplevel").strip() != str(repo.resolve()):
        raise RepoError("--repo must be the top folder of a git checkout.")
    store = safe(args.store)
    if not all((store / folder).is_dir() for folder in ("entities", "inbox", "archive")):
        raise RepoError("--store must be an existing store (entities/, inbox/, archive/).")
    # A first run's ledger folder may not exist yet: record makes it (the step 5 review).
    ledger = safe(args.ledger, parent=not args.new_ledger)
    if inside(ledger, store) or inside(ledger, repo):
        raise RepoError("The ledger lives outside the store and the repo (the core's Connectors).")
    out = safe(args.out)
    if out.exists() or inside(out, store) or inside(out, repo):
        raise RepoError("--out must be a new file outside the store and the repo.")
    boundary = sorted({boundary_path(value) for value in args.path})
    excluded = store_prefixes(repo, store)
    revision = git(repo, "rev-parse", "--verify", f"{args.revision}^{{commit}}").strip()

    value, token = load_ledger(ledger, args.repository)
    if value is None and not args.new_ledger:
        raise RepoError("No ledger at that path: pass --new-ledger for a first run, never after one.")
    if value is not None and args.new_ledger:
        raise RepoError("--new-ledger, but the ledger exists.")
    baseline = (value or {"scopes": {}})["scopes"].get(args.scope)
    if baseline:
        if args.start:
            raise RepoError("The scope's watermark sets the start; --from is for its first run only.")
        if baseline["store"] != str(store):
            raise RepoError("This scope was ingested into another store: use a new scope or ledger.")
        if baseline["boundary"] != boundary:
            raise RepoError("This scope's boundary changed: use a new scope name.")
        if not ancestor(repo, baseline["revision"], revision):
            raise RepoError("The revision doesn't descend from the scope's last one.")
        start, old = baseline["revision"], baseline["files"]
    else:
        start = git(repo, "rev-parse", "--verify", f"{args.start}^{{commit}}").strip() if args.start else None
        old = {}

    files, counts = inventory(repo, revision, boundary, excluded)
    removed = sorted(set(old) - set(files))
    known = set(files) | set(removed)
    found = commits(repo, start, revision, boundary, excluded)
    for commit in found:
        commit["paths"], commit["other"] = touched(repo, commit["oid"], boundary, excluded, known)
    if args.no_prs:
        prs = {"status": "skipped", "prs": []}
    else:
        prs = pull_requests(repo, args.gh, args.github, start, revision, boundary, excluded, known)
    groups = group(args.repository, found, prs["prs"])
    review = sorted(path for path in files if old.get(path) != files[path])
    stores = ["entities"] * bool(review or removed) + ["activity"] * bool(groups)
    result = {
        "contract": CONTRACT, "repository": args.repository, "scope": args.scope, "repo": str(repo),
        "store": str(store), "boundary": boundary, "revision": revision, "start": start, "files": files,
        "review": review, "removed": removed, "unchanged": sorted(set(files) - set(review)),
        "excluded": counts, "groups": groups, "prs": prs, "stores": stores, "nothing_new": not stores, "ledger": str(ledger), "ledger_token": token,
    }
    descriptor = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "w") as stream:
        json.dump(result, stream, indent=2)
        stream.write("\n")
    return {"action": "plan", "plan": str(out), **{key: result[key] for key in (
        "revision", "start", "review", "removed", "excluded", "stores", "nothing_new", "ledger_token")},
            "groups": [{key: chunk[key] for key in ("key", "date", "source")} for chunk in groups],
            "prs": {key: value for key, value in prs.items() if key != "prs"} | {"read": len(prs["prs"])}}


def verified_publication(result, plan_value):
    """The inbox file a successful publish of this plan's stores made, unchanged since."""
    if (not isinstance(result, dict) or result.get("action") != "publish" or result.get("placed") != []
            or sorted(result.get("stores") or []) != sorted(plan_value["stores"])):
        raise RepoError("record needs this plan's successful publish result.")
    path = safe(result.get("path", ""))
    if path.parent != Path(plan_value["store"]) / "inbox":
        raise RepoError("The publication isn't a handoff in this plan's store's inbox.")
    # SKILL.md's name, so another scope's handoff at the same revision is never taken for this one's.
    name = f"repo-{plan_value['repository']}-{plan_value['scope']}-{plan_value['revision'][:12]}.md"
    if path.name != name:
        raise RepoError(f"The handoff for this plan is named {name}.")
    raw = path.read_bytes()
    if digest(raw) != result.get("snapshot"):
        raise RepoError("The handoff changed since its publish; reconcile before recording.")
    # Ties the handoff to this plan, so a plan made later at another revision can't take its place.
    if plan_value["revision"].encode() not in raw:
        raise RepoError("The handoff doesn't name this plan's revision (its full hash) in its Source.")
    return path


@contextmanager
def locked(folder):
    descriptor = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX)
        yield
    finally:
        os.close(descriptor)


def record(args):
    plan_value = json.loads(safe(args.plan).read_bytes())
    if not isinstance(plan_value, dict) or set(plan_value) != PLAN_KEYS or plan_value["contract"] != CONTRACT:
        raise RepoError("That isn't a plan from this helper.")
    if plan_value["nothing_new"]:
        raise RepoError("The plan found nothing new: nothing was published, so nothing is recorded.")
    unreviewed = set(args.unreviewed)
    if not unreviewed <= set(plan_value["review"]):
        raise RepoError("--unreviewed names only files the plan listed for review.")
    publication = verified_publication(json.loads(safe(args.publish_result).read_bytes()), plan_value)
    ledger = safe(plan_value["ledger"], parent=False)
    if not ledger.parent.is_dir():
        if plan_value["ledger_token"] != "absent":
            raise RepoError("The ledger's folder is gone; reconcile it by hand.")
        ledger.parent.mkdir(mode=0o700, parents=True)
    with locked(ledger.parent):
        value, token = load_ledger(ledger, plan_value["repository"])
        if token != plan_value["ledger_token"]:
            raise RepoError("The ledger changed since the plan; plan again.")
        value = value or {"contract": CONTRACT, "repository": plan_value["repository"], "scopes": {}}
        # A file left unreviewed isn't recorded, so the next run offers it again (the seed's rule).
        value["scopes"][plan_value["scope"]] = {
            "store": plan_value["store"], "boundary": plan_value["boundary"],
            "revision": plan_value["revision"],
            "files": {path: sha for path, sha in plan_value["files"].items() if path not in unreviewed},
            "publication": str(publication), "processed_at_utc": datetime.now(timezone.utc).isoformat(),
        }
        raw = (json.dumps(value, indent=2, sort_keys=True) + "\n").encode()
        descriptor, staged = tempfile.mkstemp(prefix=".ledger-", dir=ledger.parent)
        try:
            with os.fdopen(descriptor, "wb") as stream:
                stream.write(raw)
                stream.flush()
                os.fsync(stream.fileno())
            if token == "absent":
                os.link(staged, ledger)  # never over a ledger made meanwhile
            else:
                os.replace(staged, ledger)
        finally:
            Path(staged).unlink(missing_ok=True)
    return {"action": "record", "ledger": str(ledger), "scope": plan_value["scope"],
            "revision": plan_value["revision"], "unreviewed": sorted(unreviewed),
            "publication": str(publication)}


def parser():
    main = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    actions = main.add_subparsers(dest="action", required=True)
    command = actions.add_parser("plan")
    command.add_argument("--repo", required=True)
    command.add_argument("--repository", required=True, help="the repo's stable name in sources")
    command.add_argument("--scope", required=True)
    command.add_argument("--path", action="append", required=True, help="a boundary path; repeatable")
    command.add_argument("--store", required=True)
    command.add_argument("--ledger", required=True)
    command.add_argument("--new-ledger", action="store_true")
    command.add_argument("--revision", default="HEAD")
    command.add_argument("--from", dest="start", help="a first run's start, excluded")
    prs = command.add_mutually_exclusive_group()
    prs.add_argument("--github", help="owner/name; default: gh's own guess from the checkout")
    prs.add_argument("--no-prs", action="store_true")
    command.add_argument("--gh", default="gh")
    command.add_argument("--out", required=True)
    command = actions.add_parser("record")
    command.add_argument("--plan", required=True)
    command.add_argument("--publish-result", required=True)
    command.add_argument("--unreviewed", action="append", default=[],
                         help="a planned file the review left as a gap; repeatable")
    return main


def main():
    args = parser().parse_args()
    try:
        result = plan(args) if args.action == "plan" else record(args)
    except (RepoError, OSError, ValueError, KeyError) as error:
        message = str(error) if isinstance(error, RepoError) else f"{type(error).__name__}; nothing recorded."
        print(json.dumps({"action": args.action, "error": message}), file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
