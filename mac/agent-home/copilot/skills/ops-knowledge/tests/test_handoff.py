"""Intake through the sibling ops-ingest-handoff skill, as both trees place it."""

from pathlib import Path
import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SKILL = Path(__file__).absolute().parents[1]
spec = importlib.util.spec_from_file_location("handoff_docs", SKILL / "scripts" / "docs.py")
kb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kb)
SIBLING = SKILL.parent / "ops-ingest-handoff"


class HandoffIntakeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Never skipped: the handoff skill sits beside this one in both trees.
        cls.support = SIBLING

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        (self.repo / ".git").mkdir()
        self.nested = self.repo / "src"
        self.nested.mkdir()
        self.bundle = self.base / "skills" / "ops-ingest-handoff"
        for relative in ("SKILL.md", "references/contract.md", "scripts/handoff.py"):
            target = self.bundle / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((self.support / relative).read_bytes())
        self.root = self.repo / "docs"
        kb.init(self.root)
        self.home_file = self.base / "home.json"
        self.home_file.write_text(json.dumps({"home": str(self.base / "no-home")}))
        self.path = self.root / "inbox" / "example.md"
        self.cwd = mock.patch.object(Path, "cwd", return_value=self.nested)
        self.cwd.start()

    def tearDown(self):
        self.cwd.stop()
        self.temporary.cleanup()

    def handoff(self, requested="entities, activity", placed="", body=None, newline="\n"):
        body = body or (
            "## Source\n\nA reported loader quarantines arrivals later than 48 hours, "
            "not exactly 48 hours. Source date and event date are unknown. "
            "Only this explanation was supplied; linked originals are unavailable.\n"
        )
        text = f"---\nstores: [{requested}]\nplaced: [{placed}]\n---\n\n{body}"
        self.path.write_bytes(text.replace("\n", newline).encode())
        return body

    def shared(self, action, token, *arguments):
        result = subprocess.run(
            [sys.executable, str(self.bundle / "scripts" / "handoff.py"), action,
             "--root", str(self.root), "--file", str(self.path), "--expect", token, *arguments],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_default_bundle_is_the_sibling_skill_and_intake_reads_only_the_handoff(self):
        for source in (
            "Meeting summary: participants reported a 48-hour quarantine boundary.",
            "GitHub summary: PR 12 merged; static diff describes a 48-hour boundary.",
            "Repository summary: revision abc contains a 48-hour boundary; not live verified.",
        ):
            with self.subTest(source=source):
                body = self.handoff(body=source + "\nCoverage: no originals or producer support.\n")
                (self.root / "entities" / "denied.md").write_text("Not authorized for Capture.")
                original = kb.read_bytes
                read_paths = []

                def read(path):
                    read_paths.append(Path(path))
                    return original(path)

                with mock.patch.object(kb, "read_bytes", side_effect=read):
                    result = kb.intake(self.root, "inbox/example.md")
                self.assertEqual(result["text"], "\n" + body)
                self.assertEqual(set(read_paths), {self.path})
                self.assertEqual(result["pending"], ["entities", "activity"])
                self.assertEqual(result["snapshot"], kb.digest(self.path.read_bytes()))
                self.assertEqual(result["helper"], str(SIBLING.resolve() / "scripts" / "handoff.py"))
                self.assertFalse((self.repo / kb.BINDING).exists())

    def test_explicit_bundle_overrides_the_sibling(self):
        self.handoff()
        before = self.path.read_bytes()
        result = kb.intake(self.root, str(self.path), self.bundle)
        self.assertEqual(result["helper"], str(self.bundle / "scripts" / "handoff.py"))
        result = subprocess.run(
            [sys.executable, str(SKILL / "scripts" / "docs.py"), "intake",
             "--home-file", str(self.home_file), "--file", "inbox/example.md",
             "--handoff-bundle", str(self.bundle)],
            cwd=self.nested, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        captured = json.loads(result.stdout)
        self.assertEqual(captured["helper"], str(self.bundle / "scripts" / "handoff.py"))
        self.assertEqual(captured["root"], str(self.root))
        self.assertEqual(captured["chosen_by"], "repo")
        self.assertEqual(captured["snapshot"], kb.digest(before))
        self.assertEqual(self.path.read_bytes(), before)

    def test_an_archived_refusal_names_what_reset_needs(self):
        # add.md: the refusal gives root, path and snapshot, and reset with them reopens the handoff.
        self.handoff(placed="entities")
        archived = self.root / "archive" / self.path.name
        self.path.rename(archived)
        refused = subprocess.run(
            [sys.executable, str(SKILL / "scripts" / "docs.py"), "intake",
             "--home-file", str(self.home_file), "--file", "archive/example.md",
             "--handoff-bundle", str(self.bundle)],
            cwd=self.nested, capture_output=True, text=True,
        )
        self.assertEqual(refused.returncode, 1, refused.stderr)
        error = json.loads(refused.stderr)
        self.assertIn("needs reset first", error["error"])
        self.assertEqual((error["root"], error["path"], error["snapshot"], error["pending"]),
                         (str(self.root), str(archived), kb.digest(archived.read_bytes()), ["activity"]))
        reset = subprocess.run(
            [sys.executable, str(self.bundle / "scripts" / "handoff.py"), "reset", "--root", error["root"],
             "--file", error["path"], "--expect", error["snapshot"]],
            cwd=self.nested, capture_output=True, text=True,
        )
        self.assertEqual(reset.returncode, 0, reset.stderr)
        reopened = kb.intake(self.root, json.loads(reset.stdout)["path"])
        self.assertEqual(reopened["pending"], ["entities", "activity"])

    def test_intake_works_outside_git_with_an_explicit_root(self):
        self.handoff()
        with mock.patch.object(Path, "cwd", return_value=self.base):
            self.assertEqual(kb.intake(self.root, str(self.path))["pending"], ["entities", "activity"])
        result = subprocess.run(
            [sys.executable, str(SKILL / "scripts" / "docs.py"), "intake",
             "--home-file", str(self.home_file), "--root", str(self.root), "--file", "inbox/example.md",
             "--handoff-bundle", str(self.bundle.relative_to(self.base))],
            cwd=self.base, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["chosen_by"], "explicit")

    def test_invalid_explicit_bundle_never_falls_back_to_the_sibling(self):
        self.handoff()
        linked = self.base / "linked-bundle"
        linked.symlink_to(self.bundle, target_is_directory=True)
        for bundle in (self.base / "missing", self.path, linked, self.bundle / ".." / "ops-ingest-handoff"):
            with self.subTest(bundle=bundle), mock.patch.object(kb.subprocess, "run") as run:
                with self.assertRaises(kb.KbError):
                    kb.intake(self.root, str(self.path), bundle)
                run.assert_not_called()

    def test_routing_and_placed_replay_supply_evidence_only_while_a_store_waits(self):
        for requested, placed, pending in (
            ("entities", "", ["entities"]),
            ("entities, activity", "activity", ["entities"]),
            ("entities, activity", "entities", ["activity"]),
            ("entities", "entities", []),
            ("activity", "", ["activity"]),
            ("", "", []),
        ):
            with self.subTest(requested=requested, placed=placed):
                self.handoff(requested, placed)
                result = kb.intake(self.root, str(self.path))
                self.assertEqual(result["pending"], pending)
                self.assertEqual("text" in result, bool(pending))
        self.handoff("entities", "entities")
        self.path.write_bytes(self.path.read_bytes() + b"\nUnannounced owner edit.\n")
        self.assertNotIn("text", kb.intake(self.root, str(self.path)))

    def test_completion_of_each_store_then_reset_reenables_capture(self):
        self.handoff(placed="activity")
        initial = kb.intake(self.root, str(self.path), self.bundle)
        body = initial["text"].encode()
        completed = self.shared("complete", initial["snapshot"], "--store", "entities", "--outcome", "placed")
        self.assertEqual(completed["placed"], ["activity", "entities"])
        self.assertTrue(completed["archive_eligible"])
        self.assertNotIn("text", kb.intake(self.root, str(self.path)))
        reset = self.shared("reset", completed["snapshot"])
        self.assertEqual(reset["placed"], [])
        self.assertEqual(kb.intake(self.root, str(self.path))["text"].encode(), body)

    def test_archived_pending_work_requires_reset_but_placed_is_noop(self):
        self.handoff()
        archived = self.root / "archive" / self.path.name
        self.path.rename(archived)
        with self.assertRaisesRegex(kb.KbError, "needs reset first"):
            kb.intake(self.root, str(archived))
        self.path = archived
        self.handoff(placed="entities, activity", newline="\r\n")
        self.assertEqual(kb.intake(self.root, str(archived))["pending"], [])
        token = kb.intake(self.root, str(archived))["snapshot"]
        result = self.shared("reset", token)
        self.assertEqual(result["path"], str(self.root / "inbox" / "example.md"))
        self.path = Path(result["path"])
        self.assertIn("\r\n", kb.intake(self.root, str(self.path))["text"])

    def test_no_output_completion_is_recorded_by_the_handoff_helper_not_intake(self):
        self.handoff("entities", body="Only a transient occurrence; no enduring subject knowledge.\n")
        result = kb.intake(self.root, str(self.path))
        self.assertEqual(result["placed"], [])
        completed = self.shared(
            "complete", result["snapshot"], "--store", "entities", "--outcome", "no-qualifying-output",
        )
        self.assertEqual(completed["placed"], ["entities"])

    def test_invalid_contract_old_fields_and_nonhandoff_inputs_fail_explicitly(self):
        for text in (
            "Loose original Markdown, not a handoff.\n",
            "---\nstores: [entities, entities]\nplaced: []\n---\nEvidence\n",
            "---\nstores: [other]\nplaced: []\n---\nEvidence\n",
            "---\nstores: [entities]\nplaced: [activity]\n---\nEvidence\n",
            "---\nstores: [entities]\nstores: []\nplaced: []\n---\nEvidence\n",
            "---\nstores: [entities]\nplaced: []\n---\n",
            "---\nstores: &p [entities]\nplaced: *p\n---\nEvidence\n",
            "---\nprojections: [knowledge]\ncompleted_projections: []\n---\nEvidence\n",
        ):
            with self.subTest(text=text):
                self.path.write_text(text)
                with self.assertRaisesRegex(kb.KbError, "Handoff validation failed"):
                    kb.intake(self.root, str(self.path))
        self.handoff()
        for path in ("example.md", "inbox/../inbox/example.md", "inbox/capture/example.md",
                     "inbox/example.py"):
            with self.subTest(path=path), self.assertRaises(kb.KbError):
                kb.intake(self.root, path)

    def test_missing_skill_or_archive_blocks_only_add(self):
        self.handoff()
        for relative in ("SKILL.md", "references/contract.md", "scripts/handoff.py"):
            path = self.bundle / relative
            original = path.read_bytes()
            path.unlink()
            with self.subTest(relative=relative):
                with self.assertRaisesRegex(kb.KbError, "ops-ingest-handoff skill is unavailable"):
                    kb.intake(self.root, str(self.path), self.bundle)
            self.assertEqual(kb.resolve_root(), self.root)
            self.assertEqual(kb.notes(self.root)["notes"], [])
            path.write_bytes(original)
        (self.root / "archive" / ".gitkeep").unlink()
        (self.root / "archive").rmdir()
        with self.assertRaisesRegex(kb.KbError, "existing archive folder"):
            kb.intake(self.root, str(self.path))

    def test_handoff_and_dependency_symlinks_and_credentials_are_rejected(self):
        self.handoff()
        linked = self.root / "inbox" / "linked.md"
        linked.symlink_to(self.path)
        with self.assertRaisesRegex(kb.KbError, "Symlink"):
            kb.intake(self.root, str(linked))
        helper = self.bundle / "scripts" / "handoff.py"
        helper.unlink()
        helper.symlink_to(self.support / "scripts" / "handoff.py")
        with self.assertRaisesRegex(kb.KbError, "Symlink"):
            kb.intake(self.root, str(self.path), self.bundle)
        helper.unlink()
        helper.write_bytes((self.support / "scripts" / "handoff.py").read_bytes())
        self.handoff(body="password: " + "x" * 24 + "\n")
        with mock.patch.object(kb.subprocess, "run") as run:
            with self.assertRaisesRegex(kb.KbError, "Excluded likely credential"):
                kb.intake(self.root, str(self.path))
            run.assert_not_called()

    def test_validation_drift_and_invalid_runtime_results_fail_without_capture(self):
        self.handoff()
        original = subprocess.run

        def drift(*args, **kwargs):
            result = original(*args, **kwargs)
            self.path.write_bytes(self.path.read_bytes() + b"\nConcurrent edit.\n")
            return result

        with mock.patch.object(kb.subprocess, "run", side_effect=drift):
            with self.assertRaisesRegex(kb.KbError, "Handoff drift after validation"):
                kb.intake(self.root, str(self.path))
        for result in (
            subprocess.CompletedProcess([], 0, "not JSON", ""),
            subprocess.CompletedProcess([], 0, "{}", ""),
            subprocess.CompletedProcess([], 0, json.dumps({"snapshot": kb.digest(self.path.read_bytes())}), ""),
            subprocess.CompletedProcess([], 1, "", "runtime traceback"),
        ):
            with self.subTest(result=result), mock.patch.object(kb.subprocess, "run", return_value=result):
                with self.assertRaises(kb.KbError):
                    kb.intake(self.root, str(self.path))

    def test_cli_rejects_multiple_handoff_arguments_and_preserves_input(self):
        self.handoff()
        before = self.path.read_bytes()
        for arguments, code in (
            (("intake", "--home-file", str(self.home_file), "--file", "inbox/example.md"), 0),
            (("intake", "--home-file", str(self.home_file), "--file", "inbox/example.md", "inbox/other.md"), 2),
            (("intake", "--file", "inbox/example.md"), 2),
        ):
            result = subprocess.run(
                [sys.executable, str(SKILL / "scripts" / "docs.py"), *arguments],
                cwd=self.nested, capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, code, result.stderr)
        self.assertEqual(self.path.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
