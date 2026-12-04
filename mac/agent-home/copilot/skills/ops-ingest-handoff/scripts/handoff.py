"""ops-ingest-handoff's helper: a handoff's validation and its checked lifecycle (core.md, The handoff).

A handoff's front matter routes it to the stores, `stores: [entities, activity]` (either, both or
neither), and `placed: []` records those already placed (specs/knowledge-management.md, open A: the
older `projections`/`completed_projections` are not accepted).
"""

from __future__ import annotations

import argparse
from contextlib import contextmanager
from dataclasses import dataclass
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
from typing import Any, Iterator

import yaml

STORES = ("entities", "activity")
FILENAME = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*\.md")


class HandoffError(Exception):
    """An explicit input, bookkeeping, or lifecycle failure."""


class StrictLoader(yaml.SafeLoader):
    """A strict YAML subset: no aliases, anchors, tags, merge keys or duplicate keys."""

    def compose_node(self, parent: yaml.Node | None, index: Any) -> yaml.Node:
        if self.check_event(yaml.AliasEvent):
            raise yaml.YAMLError("YAML aliases are not allowed")
        event = self.peek_event()
        if getattr(event, "anchor", None) is not None:
            raise yaml.YAMLError("YAML anchors are not allowed")
        if getattr(event, "tag", None) is not None:
            raise yaml.YAMLError("explicit YAML tags are not allowed")
        return super().compose_node(parent, index)

    def construct_mapping(
        self, node: yaml.MappingNode, deep: bool = False
    ) -> dict[str, Any]:
        mapping: dict[str, Any] = {}
        for key_node, value_node in node.value:
            key = self.construct_object(key_node, deep=deep)
            if not isinstance(key, str) or key == "<<":
                raise yaml.YAMLError("mapping keys must be strings; no merge keys")
            if key in mapping:
                raise yaml.YAMLError(f"duplicate YAML key {key!r}")
            mapping[key] = self.construct_object(value_node, deep=deep)
        return mapping


# Keep dates, leading-zero identifiers, and yes/no words as evidence strings.
StrictLoader.yaml_implicit_resolvers = {}
for tag, pattern, initials in (
    ("bool", r"^(?:true|false)$", "tTfF"),
    ("null", r"^(?:null|Null|NULL|~)$", "nN~"),
    ("int", r"^[-+]?(?:0|[1-9][0-9]*)$", "-+0123456789"),
    ("float", r"^[-+]?(?:(?:[0-9]+\.[0-9]*|[0-9]*\.[0-9]+)"
     r"(?:[eE][-+]?[0-9]+)?|[0-9]+[eE][-+]?[0-9]+)$", "-+0123456789."),
):
    StrictLoader.add_implicit_resolver(
        f"tag:yaml.org,2002:{tag}", re.compile(pattern, re.IGNORECASE), list(initials)
    )


@dataclass(frozen=True)
class Evidence:
    opening: bytes
    frontmatter: str
    closing: bytes
    body: bytes
    metadata: dict[str, Any]
    node: yaml.MappingNode

    @property
    def pending(self) -> list[str]:
        return [
            item for item in self.metadata["stores"]
            if item not in self.metadata["placed"]
        ]

    def with_completed(self, completed: list[str]) -> bytes:
        value = next(
            value for key, value in self.node.value
            if key.value == "placed"
        )
        start, end = value.start_mark.index, value.end_mark.index
        replacement = "[" + ", ".join(completed) + "]"
        if isinstance(value, yaml.SequenceNode) and not value.flow_style:
            replacement += "\r\n" if b"\r\n" in self.opening else "\n"
        frontmatter = (
            self.frontmatter[:start] + replacement + self.frontmatter[end:]
        ).encode("utf-8")
        raw = self.opening + frontmatter + self.closing + self.body
        updated = parse(raw)
        expected = {**self.metadata, "placed": completed}
        if updated.metadata != expected or updated.body != self.body:
            raise HandoffError("completion edit would change unrelated evidence/metadata")
        return raw


def parse(raw: bytes) -> Evidence:
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as error:
        raise HandoffError("handoff must be UTF-8") from error
    if "\0" in text:
        raise HandoffError("handoff must not contain NUL bytes")
    lines = raw.splitlines(keepends=True)
    if not lines or lines[0] not in (b"---\n", b"---\r\n"):
        raise HandoffError("handoff requires opening YAML frontmatter")
    closing = next(
        (i for i in range(1, len(lines)) if lines[i].rstrip(b"\r\n") == b"---"),
        None,
    )
    if closing is None:
        raise HandoffError("handoff requires closing YAML delimiter")
    frontmatter = b"".join(lines[1:closing]).decode("utf-8")
    body = b"".join(lines[closing + 1:])
    if not body.strip():
        raise HandoffError("handoff requires nonempty evidence")
    try:
        metadata = yaml.load(frontmatter, Loader=StrictLoader)
        node = yaml.compose(frontmatter, Loader=StrictLoader)
    except yaml.YAMLError as error:
        problem = getattr(error, "problem", None) or str(error).splitlines()[0]
        raise HandoffError(f"invalid handoff YAML: {problem}") from error
    if not isinstance(metadata, dict) or not isinstance(node, yaml.MappingNode):
        raise HandoffError("handoff frontmatter must be a mapping")
    for key in ("stores", "placed"):
        values = metadata.get(key)
        if not isinstance(values, list):
            raise HandoffError(f"{key} must be a list")
        if any(not isinstance(item, str) or item not in STORES for item in values):
            raise HandoffError(f"{key} supports only entities and activity")
        if len(values) != len(set(values)):
            raise HandoffError(f"{key} must contain unique values")
    if not set(metadata["placed"]) <= set(metadata["stores"]):
        raise HandoffError("placed must list only stores the handoff names")
    return Evidence(lines[0], frontmatter, lines[closing], body, metadata, node)


def safe_path(value: Path) -> Path:
    if ".." in value.parts or "\\" in os.fspath(value):
        raise HandoffError("path escapes and backslashes are not supported")
    path = value.absolute()
    for part in (*reversed(path.parents), path):
        if part.is_symlink():
            raise HandoffError(f"symlink paths are not supported: {part}")
    return path


def identity(info: os.stat_result) -> tuple[int, int]:
    return info.st_dev, info.st_ino


def file_state(info: os.stat_result) -> tuple[int, ...]:
    return (
        *identity(info), info.st_mode, info.st_nlink, info.st_uid, info.st_gid,
        info.st_size, info.st_mtime_ns, info.st_ctime_ns,
    )


@dataclass(frozen=True)
class Snapshot:
    path: Path
    info: os.stat_result
    raw: bytes

    @property
    def token(self) -> str:
        return hashlib.sha256(self.raw).hexdigest()


def snapshot(path: Path) -> Snapshot:
    path = safe_path(path)
    if path.suffix != ".md" or not stat.S_ISREG(path.lstat().st_mode):
        raise HandoffError("handoff must be a regular .md file")
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(descriptor, "rb") as stream:
        before = os.fstat(stream.fileno())
        if not stat.S_ISREG(before.st_mode):
            raise HandoffError("handoff must be a regular file")
        raw = stream.read()
        after = os.fstat(stream.fileno())
    if (
        file_state(before) != file_state(after)
        or file_state(after) != file_state(path.lstat())
    ):
        raise HandoffError(f"handoff drift while reading: {path}")
    return Snapshot(path, after, raw)


@dataclass(frozen=True)
class Store:
    root: Path
    directories: dict[Path, tuple[int, int]]

    def check(self) -> None:
        for path, expected in self.directories.items():
            path = safe_path(path)
            if identity(path.stat()) != expected or not path.is_dir():
                raise HandoffError(f"store directory drift: {path}")

    def file(self, value: Path, *, inbox_only: bool = False) -> Path:
        path = safe_path(value if value.is_absolute() else self.root / value)
        lanes = ("inbox",) if inbox_only else ("inbox", "archive")
        if path.parent not in tuple(self.root / lane for lane in lanes):
            raise HandoffError("select an exact direct handoff in the permitted store lane")
        return path


@contextmanager
def locked_store(root: Path) -> Iterator[Store]:
    root = safe_path(root)
    directories = {}
    for path in (root, root / "inbox", root / "archive"):
        path = safe_path(path)
        info = path.stat()
        if not stat.S_ISDIR(info.st_mode):
            raise HandoffError(f"existing store directory required: {path}")
        directories[path] = identity(info)
    descriptor = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise HandoffError("another handoff helper is writing this store") from error
        store = Store(root, directories)
        if identity(os.fstat(descriptor)) != directories[root]:
            raise HandoffError("store directory drift while locking")
        store.check()
        yield store
    finally:
        os.close(descriptor)


def check(current: Snapshot, store: Store) -> None:
    store.check()
    latest = snapshot(current.path)
    if file_state(latest.info) != file_state(current.info) or latest.raw != current.raw:
        raise HandoffError(f"handoff drift; no overwrite/removal permitted: {current.path}")


def expect(current: Snapshot, token: str) -> None:
    if current.token != token:
        raise HandoffError("handoff drift since assessment; inspect current bytes")


def vacant(path: Path, store: Store) -> None:
    store.check()
    safe_path(path)
    if os.path.lexists(path):
        raise HandoffError(f"destination collision: {path}")


@contextmanager
def staged(raw: bytes, destination: Path, mode: int) -> Iterator[Path]:
    descriptor, name = tempfile.mkstemp(prefix=".handoff-", dir=destination.parent)
    path = Path(name)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(raw)
            stream.flush()
            os.fsync(stream.fileno())
        yield path
    finally:
        path.unlink(missing_ok=True)


def replace(current: Snapshot, raw: bytes, store: Store) -> Snapshot:
    with staged(raw, current.path, stat.S_IMODE(current.info.st_mode)) as temporary:
        check(current, store)
        os.replace(temporary, current.path)
    updated = snapshot(current.path)
    store.check()
    if updated.raw != raw:
        raise HandoffError(f"post-write drift; inspect current handoff: {current.path}")
    return updated


def move(current: Snapshot, destination: Path, store: Store) -> Snapshot:
    vacant(destination, store)
    check(current, store)
    os.link(current.path, destination, follow_symlinks=False)
    try:
        # Adding a hard link changes ctime; all other source bytes/identity must match.
        linked = snapshot(destination)
        source = snapshot(current.path)
        store.check()
        if (
            identity(linked.info) != identity(current.info)
            or identity(source.info) != identity(current.info)
            or linked.raw != current.raw or source.raw != current.raw
            or source.info.st_mtime_ns != current.info.st_mtime_ns
            or source.info.st_mode != current.info.st_mode
            or source.info.st_uid != current.info.st_uid
            or source.info.st_gid != current.info.st_gid
            or source.info.st_nlink != current.info.st_nlink + 1
        ):
            raise HandoffError("handoff drift during move; source retained")
        check(linked, store)
        check(source, store)
        current.path.unlink()
    except (HandoffError, OSError) as error:
        if os.path.lexists(destination):
            if (
                not destination.is_symlink()
                and identity(destination.lstat()) == identity(current.info)
                and os.path.lexists(current.path) and not current.path.is_symlink()
                and identity(current.path.lstat()) == identity(current.info)
            ):
                destination.unlink()
            else:
                raise HandoffError(
                    f"{error}; partial move retained at {destination}; inspect both paths"
                ) from error
        raise
    result = snapshot(destination)
    store.check()
    if result.raw != current.raw:
        raise HandoffError(f"post-move drift; inspect handoff at {destination}")
    return result


def publish(source: Snapshot, destination: Path, store: Store) -> Snapshot:
    vacant(destination, store)
    with staged(source.raw, destination, 0o600) as temporary:
        staged_identity = identity(temporary.stat())
        check(source, store)
        os.link(temporary, destination, follow_symlinks=False)
        try:
            check(source, store)
            result = snapshot(destination)
            store.check()
            if result.raw != source.raw:
                raise HandoffError("published handoff drift")
        except (HandoffError, OSError) as error:
            if os.path.lexists(destination):
                if (
                    not destination.is_symlink()
                    and identity(destination.lstat()) == staged_identity
                    and destination.read_bytes() == source.raw
                ):
                    destination.unlink()
                else:
                    raise HandoffError(
                        f"{error}; changed partial publication retained at {destination}"
                    ) from error
            raise
    return result


def result(action: str, current: Snapshot) -> dict[str, Any]:
    evidence = parse(current.raw)
    return {
        "action": action,
        "path": str(current.path),
        "stores": evidence.metadata["stores"],
        "placed": evidence.metadata["placed"],
        "pending": evidence.pending,
        "archive_eligible": not evidence.pending,
        "snapshot": current.token,
    }


def run(args: argparse.Namespace) -> dict[str, Any]:
    with locked_store(args.root) as store:
        if args.action == "publish":
            if not FILENAME.fullmatch(args.name):
                raise HandoffError("name must be one lowercase-hyphenated .md filename")
            current = snapshot(args.source)
            evidence = parse(current.raw)
            if evidence.metadata["placed"]:
                raise HandoffError("a new handoff must have no placed stores")
            current = publish(current, store.root / "inbox" / args.name, store)
            return result(args.action, current)
        path = store.file(
            args.file, inbox_only=args.action in ("complete", "archive")
        )
        current = snapshot(path)
        evidence = parse(current.raw)
        if args.action == "validate":
            check(current, store)
            return result(args.action, current)
        expect(current, args.expect)
        if args.action == "complete":
            if args.store not in evidence.metadata["stores"]:
                raise HandoffError("cannot complete an unrequested store")
            completed = evidence.metadata["placed"]
            if args.store not in completed:
                current = replace(
                    current, evidence.with_completed([*completed, args.store]), store
                )
            else:
                check(current, store)
        elif args.action == "reset":
            if path.parent == store.root / "archive":
                current = move(current, store.root / "inbox" / path.name, store)
            try:
                if evidence.metadata["placed"]:
                    current = replace(current, evidence.with_completed([]), store)
                else:
                    check(current, store)
            except (HandoffError, OSError) as error:
                raise HandoffError(
                    f"reset unfinished at {current.path}: {error}; inspect before retry"
                ) from error
        elif args.action == "archive":
            if evidence.pending:
                raise HandoffError(
                    "unfinished requested stores: " + ", ".join(evidence.pending)
                )
            current = move(current, store.root / "archive" / path.name, store)
        output = result(args.action, current)
        if args.action == "complete":
            output["outcome"] = args.outcome
        return output


def parser() -> argparse.ArgumentParser:
    command = argparse.ArgumentParser(description=__doc__)
    actions = command.add_subparsers(dest="action", required=True)
    for action in ("validate", "publish", "complete", "reset", "archive"):
        sub = actions.add_parser(action)
        sub.add_argument("--root", type=Path, required=True)
        if action == "publish":
            sub.add_argument("--source", type=Path, required=True)
            sub.add_argument("--name", required=True)
        else:
            sub.add_argument("--file", type=Path, required=True)
        if action not in ("validate", "publish"):
            sub.add_argument("--expect", required=True)
        if action == "complete":
            sub.add_argument("--store", choices=STORES, required=True)
            sub.add_argument(
                "--outcome", choices=("placed", "no-qualifying-output"), required=True
            )
    return command


def main() -> int:
    args = parser().parse_args()
    try:
        output = run(args)
    except (HandoffError, OSError) as error:
        print(json.dumps({"action": args.action, "error": str(error)}), file=sys.stderr)
        return 1
    print(json.dumps(output, ensure_ascii=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
