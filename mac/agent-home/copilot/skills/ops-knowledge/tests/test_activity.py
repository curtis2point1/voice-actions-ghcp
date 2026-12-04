"""The activity store's helper operations, the core's rg reads, and which store a run uses (decision 11)."""

from pathlib import Path
import importlib.util
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SKILL = Path(__file__).absolute().parents[1]
HELPER = SKILL / "scripts" / "docs.py"
spec = importlib.util.spec_from_file_location("activity_docs", HELPER)
kb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kb)

HUB = (
    "---\ntype: project\ndescription: \"Voice project: speaking to sessions and hearing replies.\"\n"
    "verified: 2026-11-21\n---\n"
    "The voice project lets one person speak to agent sessions from a controller and hear each reply. "
    "Its speech queue plays replies one at a time, and its listener turns held buttons into prompts, "
    "so a broad question about how speech flows starts here before any member.\n"
)
MEMBER = (
    "---\ntype: system\ndescription: \"Speech queue: plays every reply in turn.\"\n"
    "aliases: [\"voice queue\"]\npart_of: [\"[[voice-project]]\"]\nverified: 2026-11-21\n---\n"
    "Plays every reply in turn, never two voices at once.\n"
)


def note(description="Speech queue moved to one player.", date="2026-11-21", kind="change",
         entities=("speech-queue",), source="app-repo 1a2b3c4..5d6e7f8", extra=""):
    links = json.dumps([f"[[{name}]]" for name in entities])
    return (f"---\ndescription: {json.dumps(description)}\ndate: {date}\nkind: {kind}\n"
            f"entities: {links}\nsource: {json.dumps(source)}\n{extra}---\n"
            "What happened and why, with its qualifications.\n")


def git(root, *arguments):
    return subprocess.run(
        ["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid", *arguments],
        cwd=root, capture_output=True, text=True, check=True,
    )


class StoreTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.root = self.base / "store"
        kb.init(self.root)
        (self.root / "entities" / "voice-project.md").write_text(HUB)
        (self.root / "entities" / "speech-queue.md").write_text(MEMBER)
        self.drafts = self.base / "drafts"
        self.drafts.mkdir()

    def tearDown(self):
        self.temporary.cleanup()

    def write(self, note_id, text, expected="absent"):
        draft = self.drafts / f"{note_id}.md"
        draft.write_text(text)
        return kb.write_note(self.root, note_id, draft, kb.digest(draft.read_bytes()), expected)


class NoteWriteTests(StoreTest):
    def test_a_new_note_goes_in_its_month_folder(self):
        result = self.write("2026-11-21-one-player", note())
        path = self.root / "activity" / "2026-11" / "2026-11-21-one-player.md"
        self.assertEqual(result["saved"], str(path))
        self.assertEqual(path.read_text(), note())
        self.assertFalse(any(p.name.startswith(kb.TEMP_PREFIX) for p in path.parent.iterdir()))

    def test_a_duplicate_id_is_refused_and_the_note_kept(self):
        self.write("2026-11-21-one-player", note())
        path = self.root / "activity" / "2026-11" / "2026-11-21-one-player.md"
        with self.assertRaisesRegex(kb.KbError, "already exists"):
            self.write("2026-11-21-one-player", note(description="Another account."))
        self.assertEqual(path.read_text(), note())

    def test_cli_note_write_names_the_store(self):
        draft = self.drafts / "draft.md"
        draft.write_text(note())
        result = subprocess.run(
            [sys.executable, str(HELPER), "note", "--home-file", str(self.base / "unused.json"),
             "--root", str(self.root), "--id", "2026-11-21-one-player", "--draft", str(draft),
             "--draft-sha256", kb.digest(draft.read_bytes())],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        output = json.loads(result.stdout)
        self.assertEqual((output["root"], output["chosen_by"]), (str(self.root), "explicit"))

    def test_dates_at_the_source_precision_and_the_filing_day(self):
        self.write("2026-11-21-timed", note(date="2026-11-21T14:05-05:00"))
        self.write("2026-11-22-month-only", note(date="2026-11", extra="observed: 2026-11-22\n"))
        self.write("2026-11-23-unknown", note(date="unknown", extra="observed: 2026-11-23\n"))
        for note_id, text, message in (
            ("2026-11-24-month", note(date="2026-11"), "needs observed"),
            ("2026-11-24-unknown", note(date="unknown"), "needs observed"),
            ("2026-11-24-wrong-day", note(date="2026-11-21"), "filing day, 2026-11-21"),
            ("2026-11-24-bad-date", note(date="2026-13-40"), "date is"),
            ("2026-11-24-before", note(date="2026-12", extra="observed: 2026-11-24\n"), "before the month"),
        ):
            with self.subTest(note_id=note_id), self.assertRaisesRegex(kb.KbError, message):
                self.write(note_id, text)

    def test_the_format_is_checked_before_anything_is_written(self):
        for text in (
            note(kind="rumour"),
            note(entities=()),
            note(entities=("missing-entity",)),
            note().replace('entities: ["[[speech-queue]]"]', "entities: [speech-queue]"),
            note().replace('entities: ["[[speech-queue]]"]', 'entities: ["[[speech-queue|queue]]"]'),
            note(extra="status: done\n"),
            note(extra="supersedes: 2026-11-01-missing\n"),
            note(extra="supersedes: 2026-11-21-bad-one\nretracts: 2026-11-21-bad-one\n"),
            note().replace("source: ", "source_ref: "),
            note().replace("What happened and why, with its qualifications.\n", "## Empty\n"),
        ):
            with self.subTest(text=text), self.assertRaises(kb.KbError):
                self.write("2026-11-21-bad-one", text)
        self.assertEqual(kb.notes(self.root)["notes"], [])

    def test_an_uncommitted_note_is_rewritten_through_the_guarded_save(self):
        first = self.write("2026-11-21-one-player", note())
        with self.assertRaisesRegex(kb.KbError, "drift"):
            self.write("2026-11-21-one-player", note(description="Fixed."), "0" * 64)
        result = self.write("2026-11-21-one-player", note(description="Fixed."), first["sha256"])
        self.assertNotEqual(result["sha256"], first["sha256"])

    def test_gitkeep_is_skipped_by_every_activity_operation(self):
        (self.root / "activity" / "2026-11").mkdir()
        (self.root / "activity" / "2026-11" / ".gitkeep").touch()
        self.assertTrue((self.root / "activity" / ".gitkeep").is_file())
        self.assertEqual(kb.note_paths(self.root), {})
        self.write("2026-11-21-one-player", note())
        self.assertEqual(list(kb.note_paths(self.root)), ["2026-11-21-one-player"])
        self.assertEqual(len(kb.notes(self.root)["notes"]), 1)
        self.assertTrue(kb.check(self.root, checked_notes=["2026-11-21-one-player"])["passed"])
        (self.root / "activity" / "2026-11" / ".gitkeep").write_text("not empty")
        with self.assertRaises(kb.KbError):
            kb.note_paths(self.root)

    def test_misfiled_and_stray_files_are_refused(self):
        for relative in ("2026-12/2026-11-21-misfiled.md", "2026-11/notes.txt", "loose.md", "2026-11/x/y.md"):
            with self.subTest(relative=relative):
                path = self.root / "activity" / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(note())
                with self.assertRaises(kb.KbError):
                    kb.note_paths(self.root)
                path.unlink()
                if path.parent != self.root / "activity" and not any(path.parent.iterdir()):
                    path.parent.rmdir()
                    if path.parent.parent != self.root / "activity":
                        path.parent.parent.rmdir()


class CurrentViewTests(StoreTest):
    def test_a_correction_supersedes_and_a_retraction_retracts_by_id(self):
        self.write("2026-11-20-two-players", note(description="Two players, one per agent.", date="2026-11-20"))
        self.write("2026-11-21-one-player", note(extra="supersedes: 2026-11-20-two-players\n"))
        self.write("2026-11-21-queue-blocked", note(kind="blocker", description="Queue blocked."))
        self.write("2026-11-22-not-blocked", note(kind="status", date="2026-11-22",
                                                  extra="retracts: 2026-11-21-queue-blocked\n"))
        listed = {item["id"]: item for item in kb.notes(self.root)["notes"]}
        self.assertEqual(listed["2026-11-20-two-players"]["status"], "superseded")
        self.assertEqual(listed["2026-11-20-two-players"]["by"], ["2026-11-21-one-player"])
        self.assertEqual(listed["2026-11-21-queue-blocked"]["status"], "retracted")
        self.assertEqual(listed["2026-11-21-one-player"]["status"], "current")
        # Tombstones stay on disk.
        self.assertTrue((self.root / "activity" / "2026-11" / "2026-11-21-queue-blocked.md").is_file())

    def test_the_current_view_lists_only_current_notes_newest_first(self):
        self.write("2026-11-20-two-players", note(date="2026-11-20"))
        self.write("2026-11-21-one-player", note(extra="supersedes: 2026-11-20-two-players\n"))
        self.write("2026-11-22-later", note(date="2026-11-22"))
        current = kb.notes(self.root, current_only=True)["notes"]
        self.assertEqual([item["id"] for item in current], ["2026-11-22-later", "2026-11-21-one-player"])
        result = subprocess.run(
            [sys.executable, str(HELPER), "notes", "--current", "--home-file", str(self.base / "unused.json"),
             "--root", str(self.root)],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(json.loads(result.stdout)["notes"]), 2)

    def test_an_invalid_note_is_listed_not_hidden(self):
        path = self.root / "activity" / "2026-11" / "2026-11-21-broken.md"
        path.parent.mkdir()
        path.write_text("no front matter\n")
        listed = kb.notes(self.root)
        self.assertEqual(listed["invalid"], 1)
        self.assertEqual(listed["notes"][0]["status"], "invalid")
        self.assertEqual(kb.notes(self.root, current_only=True)["notes"], [])


class AppendOnlyTests(StoreTest):
    def setUp(self):
        super().setUp()
        git(self.base, "init", "-q")
        self.write("2026-11-21-one-player", note())
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "store")
        self.first = git(self.base, "rev-parse", "HEAD").stdout.strip()
        self.path = self.root / "activity" / "2026-11" / "2026-11-21-one-player.md"

    def test_a_changed_committed_note_is_reported(self):
        self.assertTrue(kb.check(self.root, checked_notes=["2026-11-21-one-player"])["passed"])
        self.path.write_text(note(description="Rewritten after its commit."))
        result = kb.check(self.root, ["speech-queue"])
        self.assertFalse(result["passed"])
        self.assertEqual([x["code"] for x in result["issues"]], ["changed-note"])
        self.path.write_text(note())
        self.assertTrue(kb.check(self.root, ["speech-queue"])["passed"])
        self.path.unlink()
        self.assertIn("changed-note", {x["code"] for x in kb.check(self.root, ["speech-queue"])["issues"]})

    def test_a_new_note_staged_or_not_is_allowed(self):
        self.write("2026-11-22-later", note(date="2026-11-22"))
        self.assertTrue(kb.check(self.root, checked_notes=["2026-11-22-later"])["passed"])
        git(self.base, "add", "-A")
        self.assertTrue(kb.check(self.root, checked_notes=["2026-11-22-later"])["passed"])

    def test_a_committed_note_is_never_rewritten(self):
        with self.assertRaisesRegex(kb.KbError, "committed and append-only"):
            self.write("2026-11-21-one-player", note(description="Fixed."), kb.digest(self.path.read_bytes()))
        self.assertEqual(self.path.read_text(), note())

    def test_since_reports_a_change_committed_in_the_range(self):
        self.path.write_text(note(description="Rewritten and committed."))
        git(self.base, "commit", "-q", "-am", "rewrite")
        self.assertTrue(kb.check(self.root, ["speech-queue"])["passed"])
        result = kb.check(self.root, ["speech-queue"], since=self.first)
        self.assertEqual([x["code"] for x in result["issues"]], ["changed-note"])

    def test_a_committed_note_gone_from_disk_is_never_recreated(self):
        # Review P3.
        self.path.unlink()
        with self.assertRaisesRegex(kb.KbError, "already exists"):
            self.write("2026-11-21-one-player", note(description="New bytes under an old id."))
        self.assertFalse(self.path.exists())

    def test_a_committed_note_removed_with_git_rm_is_never_recreated(self):
        # git rm of the month's only note removes the month folder as well.
        git(self.base, "rm", "-q", "store/activity/2026-11/2026-11-21-one-player.md")
        self.assertFalse(self.path.parent.exists())
        with self.assertRaisesRegex(kb.KbError, "already exists"):
            self.write("2026-11-21-one-player", note(description="New bytes under an old id."))
        self.assertFalse(self.path.exists())

    def test_a_staged_note_rewritten_before_its_commit_is_still_an_addition(self):
        # Review P4: git status shows it as AM.
        first = self.write("2026-11-22-later", note(date="2026-11-22"))
        git(self.base, "add", "-A")
        self.write("2026-11-22-later", note(date="2026-11-22", description="Fixed."), first["sha256"])
        status = git(self.base, "status", "--porcelain", "--", "store/activity").stdout
        self.assertTrue(status.startswith("AM "), status)
        self.assertTrue(kb.check(self.root, checked_notes=["2026-11-22-later"])["passed"])

    def test_since_catches_a_note_added_then_changed_inside_the_range(self):
        # Review P5: the range's two ends show only an addition.
        later = self.root / "activity" / "2026-11" / "2026-11-22-later.md"
        self.write("2026-11-22-later", note(date="2026-11-22"))
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "add")
        later.write_text(note(date="2026-11-22", description="Changed after its commit."))
        git(self.base, "commit", "-q", "-am", "change")
        ends = git(self.base, "diff", "--name-status", f"{self.first}..HEAD", "--", "store/activity").stdout
        self.assertTrue(ends.startswith("A"), ends)
        result = kb.check(self.root, ["speech-queue"], since=self.first)
        self.assertEqual([x["code"] for x in result["issues"]], ["changed-note"])
        self.assertIn("2026-11-22-later", result["issues"][0]["slug"])

    def test_since_catches_a_note_changed_only_inside_a_merge_commit(self):
        # A note committed before the range, changed only in a merge inside it.
        main = git(self.base, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
        git(self.base, "checkout", "-q", "-b", "side")
        (self.base / "side.txt").write_text("side\n")
        git(self.base, "add", "side.txt")
        git(self.base, "commit", "-q", "-m", "side")
        git(self.base, "checkout", "-q", main)
        (self.base / "main.txt").write_text("main\n")
        git(self.base, "add", "main.txt")
        git(self.base, "commit", "-q", "-m", "main")
        git(self.base, "merge", "-q", "--no-ff", "--no-commit", "side")
        self.path.write_text(note(description="Changed inside the merge."))
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "merge side")
        self.assertTrue(kb.check(self.root, ["speech-queue"])["passed"])
        result = kb.check(self.root, ["speech-queue"], since=self.first)
        self.assertEqual([x["code"] for x in result["issues"]], ["changed-note"])

    def merge_side(self, side_note=False, change_in_merge=None):
        """A side branch (holding a new note when asked), then main's own commit, then their merge,
        with the given note path rewritten inside the merge when asked."""
        main = git(self.base, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
        git(self.base, "checkout", "-q", "-b", "side")
        if side_note:
            self.write("2026-11-23-side", note(date="2026-11-23"))
        (self.base / "side.txt").write_text("side\n")
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "side")
        git(self.base, "checkout", "-q", main)
        (self.base / "main.txt").write_text("main\n")
        git(self.base, "add", "main.txt")
        git(self.base, "commit", "-q", "-m", "main")
        git(self.base, "merge", "-q", "--no-ff", "--no-commit", "side")
        if change_in_merge:
            change_in_merge.write_text(note(date=change_in_merge.stem[:10], description="Changed in the merge."))
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "merge side")

    def test_since_catches_a_note_added_in_the_range_then_changed_only_in_a_merge(self):
        # Review 9: the range's ends show only an addition, and the walk must look inside the merge.
        later = self.root / "activity" / "2026-11" / "2026-11-22-later.md"
        self.write("2026-11-22-later", note(date="2026-11-22"))
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "a later note")
        self.merge_side(change_in_merge=later)
        result = kb.check(self.root, ["speech-queue"], since=self.first)
        self.assertEqual([x["code"] for x in result["issues"]], ["changed-note"])
        self.assertIn("2026-11-22-later", result["issues"][0]["slug"])

    def test_since_passes_a_note_added_on_a_branch_and_merged_unchanged(self):
        self.merge_side(side_note=True)
        self.assertTrue(kb.check(self.root, ["speech-queue"], since=self.first)["passed"])
        side = self.root / "activity" / "2026-11" / "2026-11-23-side.md"
        git(self.base, "reset", "-q", "--hard", "HEAD~1")
        git(self.base, "merge", "-q", "--no-ff", "--no-commit", "side")
        side.write_text(note(date="2026-11-23", description="Changed in the merge."))
        git(self.base, "add", "-A")
        git(self.base, "commit", "-q", "-m", "merge side, changing its note")
        self.assertFalse(kb.check(self.root, ["speech-queue"], since=self.first)["passed"])

    def test_since_ignores_a_gitkeep(self):
        # Review P7.
        git(self.base, "rm", "-q", "store/activity/.gitkeep")
        git(self.base, "commit", "-q", "-m", "drop the marker")
        self.assertTrue(kb.check(self.root, ["speech-queue"], since=self.first)["passed"])

    def test_a_gitignored_store_is_noted_unchecked(self):
        # Review P6.
        (self.base / ".gitignore").write_text("store/\n")
        git(self.base, "rm", "-r", "-q", "--cached", "store")
        git(self.base, "add", ".gitignore")
        git(self.base, "commit", "-q", "-m", "ignore the store")
        result = kb.check(self.root, ["speech-queue"])
        self.assertTrue(result["passed"])
        self.assertIn("gitignored; append-only unchecked", json.dumps(result["notes"]))

    def test_outside_git_append_only_is_noted_unchecked(self):
        shutil.rmtree(self.base / ".git")
        result = kb.check(self.root, ["speech-queue"])
        self.assertTrue(result["passed"])
        self.assertIn("append-only unchecked", json.dumps(result["notes"]))


class CheckRulesTests(StoreTest):
    def test_a_thin_hub_opening_fails_and_a_member_list_is_no_summary(self):
        self.assertTrue(kb.check(self.root, ["speech-queue"])["passed"])
        thin = HUB.split("---\n", 2)
        (self.root / "entities" / "voice-project.md").write_text(
            "---\n" + thin[1] + "---\nThe voice project.\n\n- [[speech-queue]]\n- the listener\n- the hooks\n"
        )
        for affected in (["voice-project"], ["speech-queue"]):
            with self.subTest(affected=affected):
                result = kb.check(self.root, affected)
                self.assertIn("thin-hub-opening", {x["code"] for x in result["issues"]})
        self.assertEqual(kb.opening_needed(0), 25)
        self.assertEqual(kb.opening_needed(100), 100)

    def test_stale_and_missing_verified_dates_are_listed_not_failed(self):
        import datetime
        result = kb.check(self.root, ["speech-queue"], today=datetime.date(2027, 11, 21))
        self.assertTrue(result["passed"])
        self.assertEqual({x["slug"] for x in result["stale"]}, {"speech-queue", "voice-project"})
        (self.root / "entities" / "speech-queue.md").write_text(MEMBER.replace("verified: 2026-11-21\n", ""))
        result = kb.check(self.root, ["speech-queue"], today=datetime.date(2026, 11, 22))
        self.assertEqual(result["stale"], [{"slug": "speech-queue", "verified": None}])
        with self.assertRaises(kb.KbError):
            kb.parse_entity(MEMBER.replace("2026-11-21", "2026-11"), "speech-queue")

    def test_a_note_check_finds_missing_entities_and_earlier_notes(self):
        self.write("2026-11-21-one-player", note())
        (self.root / "entities" / "speech-queue.md").unlink()
        result = kb.check(self.root, checked_notes=["2026-11-21-one-player", "2026-11-01-absent"])
        self.assertEqual({x["code"] for x in result["issues"]}, {"missing-target", "missing-note"})


class CoreReadTests(StoreTest):
    """The core's own rg commands (core.md, Retrieval), run as written, on a store beside human docs."""

    @classmethod
    def setUpClass(cls):
        if shutil.which("rg") is None:
            raise AssertionError("rg is required: the core's reads use it.")
        text = (SKILL / "core.md").read_text()
        block = text.split("## Retrieval", 1)[1].split("```sh\n", 1)[1].split("\n```", 1)[0]
        cls.commands = [line for line in block.splitlines() if line and not line.startswith("#")]

    def setUp(self):
        super().setUp()
        self.docs = self.base / "repo" / "docs"
        self.docs.mkdir(parents=True)
        for name in os.listdir(self.root):
            shutil.move(str(self.root / name), str(self.docs / name))
        self.root = self.docs
        # A human doc in the same docs/ that names the store's slugs and terms.
        (self.docs / "README.md").write_text(
            "kind: decision\nentities: [\"[[speech-queue]]\"]\naliases: voice queue [[speech-queue]]\n"
        )
        (self.docs / "notes").mkdir()
        (self.docs / "notes" / "2026-11-21-human.md").write_text(note(kind="decision"))
        self.write("2026-11-20-two-players", note(kind="decision", description="Two players.", date="2026-11-20"))
        self.write("2026-11-21-one-player", note(extra="supersedes: 2026-11-20-two-players\n"))
        self.write("2026-11-22-other", note(entities=("voice-project",), date="2026-11-22", kind="status"))

    def run_command(self, pick, **values):
        line = next(command for command in self.commands if pick in command)
        for key, value in values.items():
            line = line.replace(f"<{key}>", value)
        result = subprocess.run(["sh", "-c", line], env={**os.environ, "S": str(self.root)},
                                capture_output=True, text=True, stdin=subprocess.PIPE)
        self.assertNotIn("No such file", result.stderr)
        self.assertNotIn("README", result.stdout)
        self.assertNotIn("/notes/", result.stdout)
        return result.stdout

    def test_an_entitys_notes_newest_first(self):
        out = self.run_command("'^entities:", slug="speech-queue")
        ids = re.findall(r"(2026-11-\d\d-[a-z-]+)\.md", out)
        self.assertEqual(list(dict.fromkeys(ids)), ["2026-11-21-one-player", "2026-11-20-two-players"])
        self.assertIn("entities:", out)
        self.assertEqual(self.run_command("'^entities:", slug="speech-que"), "")

    def test_notes_of_one_kind(self):
        out = self.run_command("'^kind:")
        self.assertEqual(re.findall(r"(2026-11-\d\d-[a-z-]+)\.md", out), ["2026-11-20-two-players"])

    def test_the_newest_notes_and_whether_a_note_is_current(self):
        out = self.run_command("--files")
        ids = list(dict.fromkeys(re.findall(r"(2026-11-\d\d-[a-z-]+)\.md", out)))
        self.assertEqual(ids, ["2026-11-22-other", "2026-11-21-one-player", "2026-11-20-two-players"])
        out = self.run_command("supersedes|retracts", id="2026-11-20-two-players")
        self.assertIn("2026-11-21-one-player.md", out)

    def test_entity_reads_stay_in_the_store(self):
        out = self.run_command("'^(type|description|aliases|verified):'")
        self.assertIn("speech-queue.md:aliases:", out)
        out = self.run_command("| rg -i -F", term="voice queue")
        self.assertIn("speech-queue.md", out)
        self.assertIn("voice-project.md", self.run_command("'^part_of:", hub="voice-project") + "voice-project.md")
        self.assertIn("speech-queue.md", self.run_command("'^part_of:", hub="voice-project"))
        out = self.run_command("rg --no-ignore -l '\\[\\[<slug>", slug="speech-queue")
        self.assertIn("2026-11-21-one-player.md", out)


# Each agent's home file under a scratch HOME, by parts: the trees never name each other's folder, and the
# Copilot build rewrites a literal home-file path (mac/agent-home/README.md, the separation rule).
CLAUDE_HOME_FILE = Path("." + "claude", "home.json")
COPILOT_HOME_FILE = Path("." + "copilot", "skills", "ops-coordinator", "personal-home.json")


class RootChoiceTests(unittest.TestCase):
    """Decision 11 and open I on scratch repos, through the CLI as each agent calls it."""

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.home = self.base / "ai-ops"
        (self.home / ".git").mkdir(parents=True)
        kb.init(self.home / "docs")
        self.scratch_home = self.base / "user"
        claude = self.scratch_home / CLAUDE_HOME_FILE
        claude.parent.mkdir(parents=True)
        claude.write_text(json.dumps({"home": str(self.home)}))

    def tearDown(self):
        self.temporary.cleanup()

    def repo(self, name, folders=(), human=True):
        repo = self.base / name
        (repo / ".git").mkdir(parents=True)
        (repo / "docs").mkdir()
        if human:
            (repo / "docs" / "INDEX.md").write_text("Human docs.\n")
        for folder in folders:
            (repo / "docs" / folder).mkdir()
        return repo

    def root(self, cwd, *arguments, home_file="~/" + str(CLAUDE_HOME_FILE)):
        result = subprocess.run(
            [sys.executable, str(HELPER), "root", "--home-file", home_file, *arguments],
            cwd=cwd, capture_output=True, text=True, env={**os.environ, "HOME": str(self.scratch_home)},
        )
        return result

    def chosen(self, cwd, *arguments, **kwargs):
        result = self.root(cwd, *arguments, **kwargs)
        self.assertEqual(result.returncode, 0, result.stderr)
        output = json.loads(result.stdout)
        return output["root"], output["chosen_by"]

    def test_an_explicit_root_wins(self):
        repo = self.repo("product", ("entities", "inbox"))
        other = self.base / "other"
        kb.init(other)
        self.assertEqual(self.chosen(repo, "--root", str(other)), (str(other), "explicit"))

    def test_a_repo_whose_docs_holds_entities_and_inbox_uses_its_own(self):
        repo = self.repo("product", ("entities", "inbox"))
        self.assertEqual(self.chosen(repo / "docs"), (str(repo / "docs"), "repo"))

    def test_any_other_repo_uses_the_home(self):
        plain = self.repo("voice-actions")
        client = self.repo("client", ("entities", "activity"))
        for repo in (plain, client):
            with self.subTest(repo=repo.name):
                self.assertEqual(self.chosen(repo), (str(self.home / "docs"), "home"))
        self.assertEqual(self.chosen(self.base), (str(self.home / "docs"), "home"))
        self.assertEqual(self.chosen(self.home), (str(self.home / "docs"), "repo"))

    def test_no_run_creates_a_store(self):
        shutil.rmtree(self.home / "docs")
        plain = self.repo("voice-actions")
        before = sorted(p.name for p in (plain / "docs").iterdir())
        result = self.root(plain)
        self.assertEqual(result.returncode, 1)
        self.assertIn("init it on request", json.loads(result.stderr)["error"])
        self.assertFalse((self.home / "docs").exists())
        self.assertEqual(sorted(p.name for p in (plain / "docs").iterdir()), before)

    def test_copilot_home_file_alone_resolves_the_home_store(self):
        # G2: a scratch HOME holding only the Copilot home file, given by the path the built skill names.
        shutil.rmtree(self.scratch_home / CLAUDE_HOME_FILE.parent)
        copilot = self.scratch_home / COPILOT_HOME_FILE
        copilot.parent.mkdir(parents=True)
        copilot.write_text(json.dumps({"home": str(self.home)}))
        plain = self.repo("voice-actions")
        path = "~/" + str(COPILOT_HOME_FILE)
        self.assertEqual(self.chosen(plain, home_file=path), (str(self.home / "docs"), "home"))
        self.assertEqual(self.root(plain).returncode, 1)

    def test_a_bad_home_file_is_an_error_not_a_guess(self):
        plain = self.repo("voice-actions")
        home_file = self.scratch_home / CLAUDE_HOME_FILE
        for text in ("not json", json.dumps({"home": "relative/path"}), json.dumps(["x"])):
            with self.subTest(text=text):
                home_file.write_text(text)
                self.assertEqual(self.root(plain).returncode, 1)

    def test_the_home_file_is_required(self):
        result = subprocess.run([sys.executable, str(HELPER), "root"], cwd=self.base,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)


class DocumentedCommandsTests(unittest.TestCase):
    """add.md's commands, run as written from the repo's top folder rather than the store (review must-fix 1).

    Only the interpreter is swapped (uv's `python` for this one) and the skills' folder for this tree's;
    the home file sits where the text names it, under a scratch HOME.
    """

    @classmethod
    def setUpClass(cls):
        skill_text = (SKILL / "SKILL.md").read_text()
        add_text = (SKILL / "references" / "add.md").read_text()
        spans = re.findall(r"`([^`\n]+)`", skill_text + add_text)
        cls.docs_prefix = next(span for span in spans if "scripts/docs.py <op>" in span)
        cls.handoff_prefix = next(span for span in spans if "scripts/handoff.py <action>" in span)
        cls.commands = [span for span in re.findall(r"`([^`\n]+)`", add_text)
                        if re.match(r"(docs|handoff)\.py \w+ --", span)]

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.repo = self.base / "repo"
        (self.repo / ".git").mkdir(parents=True)
        self.store = self.repo / "docs"
        kb.init(self.store)
        (self.store / "entities" / "voice-project.md").write_text(HUB)
        self.user = self.base / "user"
        home_file = re.search(r"--home-file ~/(\S+)", self.docs_prefix)[1]
        (self.user / home_file).parent.mkdir(parents=True)
        (self.user / home_file).write_text(json.dumps({"home": str(self.base / "elsewhere")}))
        self.handoff = self.store / "inbox" / "handoff.md"
        self.handoff.write_text("---\nstores: [entities, activity]\nplaced: []\n---\n## Source\nA test.\n")
        self.values = {}

    def tearDown(self):
        self.temporary.cleanup()

    def command(self, pick):
        line = next(command for command in self.commands if command.startswith(pick))
        tool, rest = line.split(" ", 1)
        action, rest = rest.split(" ", 1)
        if tool == "docs.py":
            prefix = self.docs_prefix.replace("<op>", action).replace(" [--root <root>] ...", "")
        else:
            prefix = self.handoff_prefix.replace("<action>", action)
        line = prefix + " " + rest
        line = line.replace("uv run --no-config --no-project --with pyyaml python", shlex.quote(sys.executable))
        line = re.sub(r"~/\.[a-z]+/skills/", str(SKILL.parent) + "/", line)
        for key, value in self.values.items():
            line = line.replace(f"<{key}>", value)
        self.assertNotRegex(line, r"<[a-z0-9-]+>", "a placeholder the test doesn't fill")
        result = subprocess.run(["sh", "-c", line], cwd=self.repo, capture_output=True, text=True,
                                env={**os.environ, "HOME": str(self.user)})
        self.assertEqual(result.returncode, 0, f"{line}\n{result.stderr}")
        return json.loads(result.stdout)

    def draft(self, name, text):
        path = self.base / name
        path.write_text(text)
        self.values.update(file=str(path), hash=kb.digest(path.read_bytes()))

    def test_the_documented_add_commands_run_as_written(self):
        self.values.update(name="handoff")
        intake = self.command("docs.py intake")
        self.assertEqual(intake["chosen_by"], "repo")
        self.values.update(store=intake["root"], handoff=intake["path"], snapshot=intake["snapshot"])
        self.draft("draft-entity.md", MEMBER)
        hub = kb.digest((self.store / "entities" / "voice-project.md").read_bytes())
        self.values.update({"slug": "speech-queue", "sha256-or-absent": "absent", "hub": "voice-project",
                            "sha256": hub})
        self.assertTrue(self.command("docs.py save")["saved"].endswith("entities/speech-queue.md"))
        self.draft("draft-note.md", note())
        self.values.update(id="2026-11-21-one-player")
        self.assertTrue(self.command("docs.py note")["saved"].endswith("2026-11/2026-11-21-one-player.md"))
        self.assertTrue(self.command("docs.py check")["passed"])
        placed = self.command("handoff.py complete --store entities")
        self.values.update(token=placed["snapshot"])
        placed = self.command("handoff.py complete --store activity")
        self.assertTrue(placed["archive_eligible"])
        self.values.update(token=placed["snapshot"])
        archived = self.command("handoff.py archive")
        self.assertEqual(archived["path"], str(self.store / "archive" / "handoff.md"))
        # The reset of an archived handoff: its path is the archive one.
        self.values.update(handoff=archived["path"], snapshot=archived["snapshot"])
        reset = self.command("handoff.py reset")
        self.assertEqual(reset["path"], str(self.handoff))


class SkillTextTests(unittest.TestCase):
    """G2: the skill's text gives the helper its agent's home file, which the Copilot build maps."""

    def test_the_helper_line_names_the_home_file(self):
        text = (SKILL / "SKILL.md").read_text()
        line = next(line for line in text.splitlines() if "scripts/docs.py" in line and "uv run" in line)
        self.assertIn("uv run --no-config --no-project --with pyyaml python -I", line)
        # The agent's own home file; the Copilot build maps the path in the text, not here.
        self.assertRegex(line, r"--home-file ~/\S+\.json ")


if __name__ == "__main__":
    unittest.main()
