from __future__ import annotations

from contextlib import redirect_stderr, redirect_stdout
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

HELPER = Path(__file__).resolve().parents[1] / "scripts" / "handoff.py"
sys.path.insert(0, str(HELPER.parent))
import handoff


SOURCES = {
    "meeting": (
        "# Meeting evidence\n\n"
        "The synthetic team reported that the release was blocked on a schema "
        "decision. This was reported, not independently observed. The explanation "
        "ties the ingestion boundary to the unchanged consumer interface.\n\n"
        "Coverage: one meeting's consolidated notes; no transcript or recording "
        "is available to consumers. Reference: synthetic meeting alpha.\n"
        "Event time: 2026-10-08, exact time unknown. Observation: 2026-10-09. "
        "No deadline or individual decision-maker was established.\n"
    ),
    "github": (
        "# GitHub evidence\n\n"
        "Synthetic merged PR #42 introduced a checked handoff boundary in commit "
        "abc123. The supplied account reports its rationale; test execution "
        "was not independently observed. A reviewer disagreed about retry safety, "
        "and that disagreement remains unresolved.\n\n"
        "Coverage: supplied merged-PR/commit account only; raw patches, comments, "
        "API payloads, and producer state are unavailable.\n"
        "Merge event: 2026-10-08. Source update: 2026-10-09. Observation: "
        "2026-10-10. The next-release suggestion is not a deadline.\n"
    ),
    "repository": (
        "# Repository evidence\n\n"
        "At synthetic revision def456, the parser validates routing before "
        "placement. The account explains the validation/publication boundary "
        "and its reason together. Runtime compatibility is an interpretation, "
        "not an executed-check result.\n\n"
        "Coverage: parser and publication paths; unrelated modules and original "
        "code are unavailable. Runtime behavior outside those paths is unknown.\n"
        "Observation: 2026-10-10. Commit event time and actors are unknown. "
        "No source-update time or future deadline was established.\n"
    ),
}


def document(
    stores: tuple[str, ...] = ("entities", "activity"),
    completed: tuple[str, ...] = (),
    body: str = SOURCES["meeting"],
) -> bytes:
    return (
        "---\nstores: [" + ", ".join(stores) + "]\n"
        "placed: [" + ", ".join(completed) + "]\n"
        "---\n\n" + body
    ).encode()


class HandoffTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="handoff-test-")
        self.addCleanup(self.temporary.cleanup)
        self.base = Path(self.temporary.name).resolve()
        self.root = self.base / "docs"
        (self.root / "inbox").mkdir(parents=True)
        (self.root / "archive").mkdir()

    def call(self, action: str, file: str = "inbox/evidence.md", **kwargs):
        arguments = [action, "--root", str(self.root)]
        if action != "publish":
            arguments += ["--file", file]
        for key, value in kwargs.items():
            arguments += ["--" + key.replace("_", "-"), str(value)]
        return handoff.run(handoff.parser().parse_args(arguments))

    def save(self, raw: bytes | None = None, lane: str = "inbox") -> Path:
        path = self.root / lane / "evidence.md"
        path.write_bytes(document() if raw is None else raw)
        return path

    def token(self, file: str = "inbox/evidence.md") -> str:
        return self.call("validate", file)["snapshot"]

    def complete(self, store: str, outcome: str = "placed"):
        return self.call(
            "complete", store=store, outcome=outcome, expect=self.token()
        )

    def test_three_source_handoffs_use_one_interface_without_producer_support(self):
        for source, body in SOURCES.items():
            with self.subTest(source=source):
                staged = self.base / f"{source}.md"
                raw = document(body=body)
                staged.write_bytes(raw)
                output = self.call("publish", source=staged, name=f"{source}.md")
                file = f"inbox/{source}.md"
                self.assertEqual(["entities", "activity"], output["pending"])
                self.assertEqual(raw, Path(output["path"]).read_bytes())
                for store in ("entities", "activity"):
                    output = self.call(
                        "complete", file, store=store,
                        outcome="no-qualifying-output", expect=output["snapshot"],
                    )
                output = self.call("archive", file, expect=output["snapshot"])
                self.assertEqual(self.root / "archive" / f"{source}.md", Path(output["path"]))
                self.assertEqual(handoff.parse(raw).body, handoff.parse(Path(output["path"]).read_bytes()).body)
                self.assertFalse((self.root / file).exists())
        self.assertEqual([], list(self.root.rglob("*.json")))
        self.assertEqual([], list(self.root.rglob(".handoff-*")))

    def test_all_four_routing_selections_and_independent_completion(self):
        for requested in ((), ("entities",), ("activity",), ("entities", "activity")):
            with self.subTest(requested=requested):
                path = self.save(document(requested))
                output = self.call("validate")
                self.assertEqual(list(requested), output["pending"])
                self.assertEqual(not requested, output["archive_eligible"])
                for store in reversed(requested):
                    output = self.complete(store)
                    self.assertIn(store, output["placed"])
                before = path.read_bytes()
                output = self.call("archive", expect=output["snapshot"])
                self.assertEqual(before, Path(output["path"]).read_bytes())
                Path(output["path"]).unlink()

    def test_no_output_success_and_incomplete_work_leave_other_store_pending(self):
        self.save()
        for unfinished_reason in ("failed", "blocked", "partial", "ambiguous", "permission-required"):
            with self.subTest(reason=unfinished_reason):
                output = self.complete("entities", "no-qualifying-output")
                self.assertEqual(["entities"], output["placed"])
                self.assertEqual(["activity"], output["pending"])
                with self.assertRaisesRegex(handoff.HandoffError, "unfinished.*activity"):
                    self.call("archive", expect=output["snapshot"])
                with self.assertRaises(SystemExit):
                    with redirect_stderr(io.StringIO()):
                        handoff.parser().parse_args([
                            "complete", "--root", str(self.root), "--file", "inbox/evidence.md",
                            "--store", "activity", "--expect", output["snapshot"],
                            "--outcome", unfinished_reason,
                        ])
        self.assertTrue((self.root / "inbox/evidence.md").exists())
        self.assertEqual([], list((self.root / "archive").iterdir()))

    def test_complete_is_idempotent_and_unrequested_work_fails(self):
        path = self.save(document(("entities",)))
        output = self.complete("entities")
        info = path.stat()
        self.assertEqual(output, self.complete("entities"))
        self.assertEqual(info.st_mtime_ns, path.stat().st_mtime_ns)
        with self.assertRaisesRegex(handoff.HandoffError, "unrequested"):
            self.complete("activity")

    def test_explicit_reset_of_archived_or_edited_inbox_preserves_evidence(self):
        path = self.save()
        self.complete("activity")
        output = self.complete("entities")
        output = self.call("archive", expect=output["snapshot"])
        path = Path(output["path"])
        path.write_bytes(path.read_bytes() + b"\nOwner correction: event time remains unknown.\n")
        before = handoff.parse(path.read_bytes())
        current = self.call("validate", "archive/evidence.md")
        self.assertTrue(current["archive_eligible"])
        self.assertEqual(["activity", "entities"], current["placed"])
        output = self.call("reset", "archive/evidence.md", expect=current["snapshot"])
        self.assertFalse(path.exists())
        path = Path(output["path"])
        self.assertEqual(before.body, handoff.parse(path.read_bytes()).body)
        self.assertEqual([], output["placed"])
        self.assertEqual(["entities", "activity"], output["pending"])
        self.complete("entities")
        path.write_bytes(path.read_bytes() + b"\nAnother explicit correction.\n")
        body = handoff.parse(path.read_bytes()).body
        output = self.call("reset", expect=self.token())
        self.assertEqual(body, handoff.parse(path.read_bytes()).body)
        self.assertEqual([], output["placed"])
        self.assertEqual([], list((self.root / "archive").iterdir()))

    def test_metadata_body_and_file_mode_survive_completion_reset_and_archive(self):
        formats = (
            b'stores: [entities, activity]\nplaced: [] # own comment\n',
            b'stores:\n  - entities\n  - activity\nplaced:\n  - activity\n',
            b'{stores: [entities, activity], placed: [], extra: yes}\n',
        )
        for fields in formats:
            for newline in (b"\n", b"\r\n"):
                with self.subTest(fields=fields, newline=newline):
                    raw = (
                        b"---\n" + fields
                        + (b"" if fields.startswith(b"{") else
                           b'# retained metadata\nextra: {date: 2026-10-10, nested: [yes, 012, true]}\n')
                        + b"---\n\n# Evidence\n\nQualified prose: caf\xc3\xa9.\n"
                    ).replace(b"\n", newline)
                    path = self.save(raw)
                    path.chmod(0o640)
                    original = handoff.parse(raw)
                    self.complete("entities")
                    self.complete("activity")
                    after = handoff.parse(path.read_bytes())
                    self.assertEqual(original.metadata["extra"], after.metadata["extra"])
                    self.assertEqual(original.body, after.body)
                    output = self.call("archive", expect=self.token())
                    archived = Path(output["path"])
                    self.assertEqual(0o640, archived.stat().st_mode & 0o777)
                    output = self.call("reset", "archive/evidence.md", expect=output["snapshot"])
                    self.assertEqual(original.body, handoff.parse(path.read_bytes()).body)
                    self.assertEqual(original.metadata["extra"], handoff.parse(path.read_bytes()).metadata["extra"])
                    self.assertEqual(0o640, path.stat().st_mode & 0o777)
                    self.assertEqual([], output["placed"])

    def test_invalid_transport_and_routing_fail_before_any_mutation(self):
        invalid = (
            b"# No frontmatter\n",
            b"---\nstores: []\nplaced: []\n",
            b"---\nstores: []\nplaced: []\n---\n \n",
            document().replace(b"placed: []\n", b""),
            document().replace(b"stores: [entities, activity]", b"stores: entities"),
            document().replace(b"placed: []", b"placed: null"),
            document().replace(b"[entities, activity]", b"[unsupported]"),
            document().replace(b"[entities, activity]", b"[entities, entities]"),
            document().replace(b"[entities, activity]", b"[1, true, {}]"),
            document(("entities",), ("activity",)),
            document(completed=("entities", "entities")),
            document().replace(b"placed: []", b"placed: [unsupported]"),
            document().replace(b"stores:", b"stores: []\nstores:", 1),
            document().replace(b"placed: []", b"placed: ["),
            document().replace(b"placed: []", b"placed: !!seq []"),
            document().replace(b"placed: []", b"placed: &anchor []"),
            document().replace(b"placed: []", b"placed: *anchor"),
            document().replace(b"placed: []", b"placed: []\n<<: {}"),
            document().replace(b"placed: []", b"placed: []\n1: value"),
            document().replace(b"placed: []", b"placed: []\nextra: {key: one, key: two}"),
            document().replace(b"placed: []", b"placed: []\n...\nstores: []"),
            # The older routing fields, and their value names, are not accepted (open A).
            b"---\nprojections: [knowledge, activity]\ncompleted_projections: []\n---\n# Evidence\n",
            document().replace(b"[entities, activity]", b"[knowledge, activity]"),
            b"---\n[]\n---\n# Evidence\n",
            document() + b"\xff",
            document() + b"\0",
        )
        for raw in invalid:
            with self.subTest(raw=raw):
                path = self.save(raw)
                with self.assertRaises(handoff.HandoffError):
                    self.call("validate")
                self.assertEqual(raw, path.read_bytes())
                self.assertEqual([], list((self.root / "archive").iterdir()))

    def test_publication_rejects_precompleted_evidence_bad_names_and_collisions(self):
        source = self.base / "source.md"
        source.write_bytes(document(completed=("entities",)))
        with self.assertRaisesRegex(handoff.HandoffError, "no placed"):
            self.call("publish", source=source, name="evidence.md")
        source.write_bytes(document())
        for name in ("../escape.md", "Bad_Name.md", "nested/name.md", "evidence.txt"):
            with self.subTest(name=name), self.assertRaises(handoff.HandoffError):
                self.call("publish", source=source, name=name)
        path = self.save(b"unrelated candidate; never overwrite")
        with self.assertRaisesRegex(handoff.HandoffError, "collision"):
            self.call("publish", source=source, name=path.name)
        self.assertEqual(b"unrelated candidate; never overwrite", path.read_bytes())

    def test_archive_and_return_collisions_preserve_both_files(self):
        inbox = self.save(document(completed=("entities", "activity")))
        archive = self.save(b"unrelated retained staging", "archive")
        with self.assertRaisesRegex(handoff.HandoffError, "collision"):
            self.call("archive", expect=self.token())
        archive.write_bytes(document(completed=("entities", "activity")))
        before = inbox.read_bytes(), archive.read_bytes()
        with self.assertRaisesRegex(handoff.HandoffError, "collision"):
            self.call("reset", "archive/evidence.md", expect=self.token("archive/evidence.md"))
        self.assertEqual(before, (inbox.read_bytes(), archive.read_bytes()))

    def test_path_boundary_symlinks_missing_directories_and_nonregular_files(self):
        path = self.save()
        outside = self.base / "outside.md"
        outside.write_bytes(document())
        for value in (outside, "../outside.md", "entities/evidence.md"):
            with self.subTest(value=value), self.assertRaises(handoff.HandoffError):
                self.call("validate", str(value))
        link = self.root / "inbox/link.md"
        link.symlink_to(outside)
        with self.assertRaisesRegex(handoff.HandoffError, "symlink"):
            self.call("validate", "inbox/link.md")
        directory = self.root / "inbox/directory.md"
        directory.mkdir()
        with self.assertRaisesRegex(handoff.HandoffError, "regular"):
            self.call("validate", "inbox/directory.md")
        linked_root = self.base / "linked-docs"
        linked_root.symlink_to(self.root, target_is_directory=True)
        with self.assertRaisesRegex(handoff.HandoffError, "symlink"):
            handoff.run(handoff.parser().parse_args([
                "validate", "--root", str(linked_root), "--file", "inbox/evidence.md",
            ]))
        missing_root = self.base / "uninitialized"
        with self.assertRaises(FileNotFoundError):
            with handoff.locked_store(missing_root):
                pass
        self.assertFalse(missing_root.exists())
        self.assertEqual(document(), path.read_bytes())

    def test_stale_assessment_token_blocks_mutation_without_automatic_reset(self):
        path = self.save()
        old = self.token()
        output = self.complete("entities")
        with self.assertRaisesRegex(handoff.HandoffError, "since assessment"):
            self.call(
                "complete", store="activity", outcome="placed", expect=old
            )
        path.write_bytes(path.read_bytes() + b"\nUnannounced edit.\n")
        current = self.call("validate")
        self.assertEqual(["entities"], current["placed"])
        self.assertNotEqual(output["snapshot"], current["snapshot"])
        with self.assertRaisesRegex(handoff.HandoffError, "since assessment"):
            self.call("reset", expect=output["snapshot"])

    def test_in_operation_drift_stops_each_write_and_preserves_edits(self):
        original_check = handoff.check
        for action in ("complete", "reset", "archive", "publish"):
            with self.subTest(action=action):
                path = self.save(document(completed=("entities", "activity")))
                source = self.base / "source.md"
                source.write_bytes(document())
                affected = source if action == "publish" else path
                token = self.token()
                modified = affected.read_bytes() + b"\nConcurrent edit.\n"

                def drift(current, store):
                    affected.write_bytes(modified)
                    return original_check(current, store)

                with patch.object(handoff, "check", side_effect=drift):
                    with self.assertRaisesRegex(handoff.HandoffError, "drift"):
                        if action == "publish":
                            self.call(action, source=source, name="published.md")
                        elif action == "complete":
                            # Reset first to make completion an actual write.
                            path.write_bytes(document())
                            token = handoff.snapshot(path).token
                            modified = path.read_bytes() + b"\nConcurrent edit.\n"
                            self.call(action, store="entities", outcome="placed", expect=token)
                        else:
                            self.call(action, expect=token)
                self.assertEqual(modified, affected.read_bytes())
                self.assertEqual([], list((self.root / "archive").iterdir()))
                self.assertFalse((self.root / "inbox/published.md").exists())
                self.assertEqual([], list(self.root.rglob(".handoff-*")))

    def test_drift_after_link_preserves_source_and_removes_owned_move_link(self):
        path = self.save(document(completed=("entities", "activity")))
        token = self.token()
        real_link = handoff.os.link
        edited = path.read_bytes() + b"\nConcurrent source edit during move.\n"

        def link_then_edit(source, destination, **kwargs):
            real_link(source, destination, **kwargs)
            path.write_bytes(edited)

        with patch.object(handoff.os, "link", side_effect=link_then_edit):
            with self.assertRaisesRegex(handoff.HandoffError, "drift"):
                self.call("archive", expect=token)
        self.assertEqual(edited, path.read_bytes())
        self.assertEqual([], list((self.root / "archive").iterdir()))

    def test_move_drift_retains_changed_destination_or_only_remaining_copy(self):
        real_link = handoff.os.link
        for change in ("replace-destination", "remove-source", "change-mode"):
            with self.subTest(change=change):
                path = self.save(document(completed=("entities", "activity")))
                original = path.read_bytes()
                token = self.token()
                destination = self.root / "archive/evidence.md"

                def link_then_change(source, target, **kwargs):
                    real_link(source, target, **kwargs)
                    if change == "replace-destination":
                        replacement = self.base / "replacement.md"
                        replacement.write_bytes(original + b"\nConcurrent destination edit.\n")
                        replacement.replace(target)
                    elif change == "remove-source":
                        path.unlink()
                    else:
                        path.chmod(0o640 if path.stat().st_mode & 0o777 != 0o640 else 0o600)

                with patch.object(handoff.os, "link", side_effect=link_then_change):
                    with self.assertRaises((handoff.HandoffError, OSError)):
                        self.call("archive", expect=token)
                if change == "replace-destination":
                    self.assertEqual(original, path.read_bytes())
                    self.assertTrue(destination.read_bytes().endswith(b"Concurrent destination edit.\n"))
                elif change == "remove-source":
                    self.assertFalse(path.exists())
                    self.assertEqual(original, destination.read_bytes())
                else:
                    self.assertEqual(original, path.read_bytes())
                    self.assertFalse(destination.exists())
                destination.unlink(missing_ok=True)

    def test_publication_after_link_drift_cleans_only_unchanged_owned_output(self):
        real_link = handoff.os.link
        for edit_destination in (False, True):
            with self.subTest(edit_destination=edit_destination):
                source = self.base / "source.md"
                source.write_bytes(document())
                destination = self.root / "inbox/published.md"

                def link_then_edit(temporary, target, **kwargs):
                    real_link(temporary, target, **kwargs)
                    changed = destination if edit_destination else source
                    changed.write_bytes(changed.read_bytes() + b"\nConcurrent edit.\n")

                with patch.object(handoff.os, "link", side_effect=link_then_edit):
                    with self.assertRaisesRegex(handoff.HandoffError, "drift"):
                        self.call("publish", source=source, name=destination.name)
                self.assertEqual(edit_destination, destination.exists())
                if destination.exists():
                    self.assertTrue(destination.read_bytes().endswith(b"Concurrent edit.\n"))
                    destination.unlink()
                self.assertEqual([], list(self.root.rglob(".handoff-*")))

    def test_move_permission_failure_retains_source_and_reports_failure(self):
        path = self.save(document(completed=("entities", "activity")))
        token = self.token()
        real_unlink = Path.unlink

        def denied_unlink(target, *args, **kwargs):
            if target == path:
                raise PermissionError("synthetic removal denied")
            return real_unlink(target, *args, **kwargs)

        with patch.object(Path, "unlink", denied_unlink):
            with self.assertRaisesRegex(PermissionError, "removal denied"):
                self.call("archive", expect=token)
        self.assertTrue(path.exists())
        self.assertEqual([], list((self.root / "archive").iterdir()))

    def test_return_then_reset_failure_reports_actual_inbox_location(self):
        self.save(document(completed=("entities", "activity")), "archive")
        token = self.token("archive/evidence.md")
        with patch.object(handoff, "replace", side_effect=PermissionError("synthetic write denied")):
            with self.assertRaisesRegex(handoff.HandoffError, "reset unfinished.*inbox"):
                self.call("reset", "archive/evidence.md", expect=token)
        self.assertFalse((self.root / "archive/evidence.md").exists())
        self.assertEqual(
            ["entities", "activity"], self.call("validate")["placed"]
        )
        self.assertEqual([], self.call("reset", expect=self.token())["placed"])

    def test_store_directory_drift_and_helper_contention_fail_explicitly(self):
        path = self.save()
        with handoff.locked_store(self.root) as store:
            with self.assertRaisesRegex(handoff.HandoffError, "another handoff"):
                with handoff.locked_store(self.root):
                    pass
            (self.root / "inbox").rename(self.root / "old-inbox")
            (self.root / "inbox").mkdir()
            with self.assertRaisesRegex(handoff.HandoffError, "directory drift"):
                handoff.check(handoff.snapshot(self.root / "old-inbox" / path.name), store)
        self.assertEqual(document(), (self.root / "old-inbox" / path.name).read_bytes())

    def test_cli_runs_outside_checkout_and_returns_explicit_json_errors(self):
        path = self.save(document(()))
        command = [
            sys.executable, str(HELPER), "validate", "--root", str(self.root),
            "--file", "inbox/evidence.md",
        ]
        process = subprocess.run(command, cwd=self.base, capture_output=True, text=True)
        self.assertEqual(0, process.returncode, process.stderr)
        output = json.loads(process.stdout)
        self.assertTrue(output["archive_eligible"])
        self.assertEqual(
            {"action", "path", "stores", "placed",
             "pending", "archive_eligible", "snapshot"}, set(output)
        )
        path.write_bytes(b"malformed")
        process = subprocess.run(command, cwd=self.base, capture_output=True, text=True)
        self.assertEqual(1, process.returncode)
        self.assertEqual("", process.stdout)
        self.assertEqual({"action", "error"}, set(json.loads(process.stderr)))
        out, err = io.StringIO(), io.StringIO()
        with patch.object(sys, "argv", command[1:]), redirect_stdout(out), redirect_stderr(err):
            self.assertEqual(1, handoff.main())
        self.assertIn("error", json.loads(err.getvalue()))


if __name__ == "__main__":
    unittest.main()
