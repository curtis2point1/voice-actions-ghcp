"""ops-brief's helper on scratch stores: where a brief may be written, what a draft must hold, and that a
second write regenerates the file whole."""

from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import unittest

SKILL = Path(__file__).absolute().parents[1]
HELPER = SKILL / "scripts" / "brief.py"

SECTIONS = ["Purpose and scope", "Decisions", "Participating entities", "Dependencies", "Current coordination",
            "Rests on"]


class BriefTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.store = self.base / "docs"
        for folder in ("entities", "activity", "inbox", "archive"):
            (self.store / folder).mkdir(parents=True)
        (self.store / "entities" / "speech-queue.md").write_text("---\ntype: system\n---\nPlays replies.\n")
        (self.store / "entities" / "mac-voice.md").write_text("---\ntype: project\n---\nThe Mac voice.\n")
        month = self.store / "activity" / "2026-11"
        month.mkdir()
        (month / "2026-11-20-two-players.md").write_text("---\ndate: 2026-11-20\nkind: decision\n---\nTwo.\n")
        (month / "2026-11-21-one-player.md").write_text(
            "---\ndate: 2026-11-21\nkind: decision\nsupersedes: 2026-11-20-two-players\n---\nOne.\n")
        self.out = self.base / "briefs" / "mac-voice.md"
        self.out.parent.mkdir()
        self.run_folder = self.base / "run"
        self.run_folder.mkdir()

    def tearDown(self):
        self.temporary.cleanup()

    def helper(self, *args):
        done = subprocess.run([sys.executable, "-I", str(HELPER), *args], capture_output=True, text=True,
                              cwd=self.run_folder)
        stream = done.stdout if done.returncode == 0 else done.stderr
        return done.returncode, json.loads(stream)

    def draft(self, body="Uses [[speech-queue]]; decided in [[2026-11-21-one-player]].", subject="mac-voice",
              store=None, sections=SECTIONS, name="draft.md"):
        matter = f"---\ngenerator: ops-brief\nsubject: {subject}\nstore: {store or self.store.resolve()}\n" \
                 "generated: 2026-11-21\n---\n# Mac voice: project brief\n\n"
        text = matter + "".join(f"## {section}\n{body}\n\n" for section in sections)
        path = self.run_folder / name
        path.write_text(text)
        return path

    def write(self, draft=None, out=None, root=None):
        return self.helper("write", "--root", root or str(self.store), "--out", str(out or self.out),
                           "--draft", str(draft or self.draft()))

    def test_check_allows_a_new_path_outside_the_four_folders_and_says_create(self):
        code, reply = self.helper("check", "--root", str(self.store), "--out", str(self.out))
        self.assertEqual(code, 0, reply)
        self.assertEqual(reply["run"], "create")
        self.assertEqual(reply["root"], str(self.store.resolve()))
        code, reply = self.helper("check", "--root", str(self.store), "--out", str(self.store / "brief.md"))
        self.assertEqual(code, 0, reply)  # docs/ itself holds human docs: outside the four folders

    def test_check_refuses_a_path_in_each_store_folder(self):
        for folder in ("entities", "activity", "inbox", "archive"):
            with self.subTest(folder=folder):
                code, reply = self.helper("check", "--root", str(self.store), "--out",
                                          str(self.store / folder / "brief.md"))
                self.assertEqual(code, 1)
                self.assertIn(f"store's {folder}/", reply["error"])

    def test_check_refuses_a_store_folder_reached_through_a_symlinked_parent(self):
        link = self.base / "link"
        link.symlink_to(self.store / "entities")
        code, reply = self.helper("check", "--root", str(self.store), "--out", str(link / "brief.md"))
        self.assertEqual(code, 1)
        self.assertIn("entities/", reply["error"])

    def test_a_case_variant_of_a_store_folder_or_root_is_refused_and_writes_nothing(self):
        # On a case-insensitive volume (macOS's default) ENTITIES/ is entities/; on a case-sensitive one the
        # folder doesn't exist. Either way the brief never lands in the store (the step 6 review's probe).
        cases = [(str(self.store), f"{self.store}/ENTITIES/brief.md"),
                 (str(self.store), f"{self.store}/Activity/2026-11/brief.md"),
                 (str(self.store), f"{self.store}/INBOX/brief.md"),
                 (str(self.store), f"{self.base}/DOCS/entities/brief.md"),
                 (str(self.store).upper(), f"{self.store}/entities/brief.md")]
        for root, out in cases:
            with self.subTest(root=root, out=out):
                code, reply = self.write(root=root, out=out)
                self.assertEqual(code, 1, reply)
                self.assertRegex(reply["error"], r"inside the store's|folder doesn't exist|not a store")
        self.assertEqual(sorted(path.name for path in (self.store / "entities").iterdir()),
                         ["mac-voice.md", "speech-queue.md"])
        self.assertEqual(sorted(path.name for path in (self.store / "inbox").iterdir()), [])

    def test_a_path_in_another_store_is_refused(self):
        other = self.base / "other" / "docs"
        for folder in ("entities", "inbox", "activity"):
            (other / folder).mkdir(parents=True)
        for folder in ("entities", "activity"):
            with self.subTest(folder=folder):
                code, reply = self.helper("check", "--root", str(self.store), "--out", str(other / folder / "b.md"))
                self.assertEqual(code, 1)
                self.assertIn(f"another store's {folder}/", reply["error"])
        code, reply = self.helper("check", "--root", str(self.store), "--out", str(other / "brief.md"))
        self.assertEqual(code, 0, reply)  # beside another store's folders, as beside this one's

    def test_a_folder_agents_load_as_instructions_is_refused(self):
        for folder in (".claude", ".github/instructions", ".copilot", ".Claude"):
            with self.subTest(folder=folder):
                (self.base / "repo" / folder).mkdir(parents=True, exist_ok=True)
                code, reply = self.helper("check", "--root", str(self.store), "--out",
                                          str(self.base / "repo" / folder / "brief.md"))
                self.assertEqual(code, 1)
                self.assertIn("agents load as instructions", reply["error"])

    def test_check_refuses_bad_paths(self):
        target = self.base / "elsewhere.md"
        target.write_text("---\ngenerator: ops-brief\n---\n")
        (self.base / "briefs" / "link.md").symlink_to(target)
        cases = {"relative.md": "absolute", str(self.base / "briefs" / "brief.txt"): ".md",
                 str(self.base / "briefs" / ".." / "x.md"): "'..'", str(self.base / "briefs" / "link.md"): "symlink",
                 str(self.base / "missing" / "x.md"): "folder doesn't exist"}
        for out, error in cases.items():
            with self.subTest(out=out):
                code, reply = self.helper("check", "--root", str(self.store), "--out", out)
                self.assertEqual(code, 1)
                self.assertIn(error, reply["error"])

    def test_check_refuses_a_folder_that_is_no_store(self):
        code, reply = self.helper("check", "--root", str(self.base / "briefs"), "--out", str(self.out))
        self.assertEqual(code, 1)
        self.assertIn("not a store", reply["error"])

    def test_an_existing_file_not_written_by_the_helper_is_never_replaced(self):
        for text in ("# Notes by hand\n", "---\ntitle: notes\n---\nKept.\n", ""):
            with self.subTest(text=text):
                self.out.write_text(text)
                code, reply = self.write()
                self.assertEqual(code, 1)
                self.assertIn("isn't a brief ops-brief wrote", reply["error"])
                self.assertEqual(self.out.read_text(), text)

    def test_write_creates_then_a_second_write_regenerates_the_file_whole(self):
        code, first = self.write()
        self.assertEqual(code, 0, first)
        self.assertEqual(first["run"], "created")
        self.assertEqual(first["entities"], ["speech-queue"])
        self.assertEqual(first["notes"], ["2026-11-21-one-player"])
        code, check = self.helper("check", "--root", str(self.store), "--out", str(self.out))
        self.assertEqual(check["run"], "regenerate")
        second_draft = self.draft(body="Now only [[speech-queue]].", name="draft2.md")
        code, second = self.write(second_draft)
        self.assertEqual(code, 0, second)
        self.assertEqual(second["run"], "regenerated")
        self.assertEqual(self.out.read_text(), second_draft.read_text())
        self.assertNotIn("one-player", self.out.read_text())
        self.assertEqual([path.name for path in self.out.parent.iterdir()], ["mac-voice.md"])  # no temporary left

    def test_write_lists_a_cited_note_that_a_later_note_supersedes(self):
        code, reply = self.write(self.draft(body="Was [[2026-11-20-two-players]], now [[2026-11-21-one-player]]."))
        self.assertEqual(code, 0, reply)
        self.assertEqual(reply["replaced_notes_cited"],
                         {"2026-11-20-two-players": [{"supersedes": "2026-11-21-one-player"}]})

    def test_write_refuses_a_draft_out_of_form_and_writes_nothing(self):
        cases = {
            "links that name no entity or note": self.draft(body="Uses [[no-such-thing]].", name="a.md"),
            "'subject: <slug>'": self.draft(subject="unknown", name="b.md"),
            "'store:": self.draft(store="/elsewhere", name="c.md"),
            "the sections must be exactly": self.draft(sections=SECTIONS[:-1], name="d.md"),
        }
        no_matter = self.run_folder / "e.md"
        no_matter.write_text("# A brief\n\n## Purpose and scope\n")
        cases["starts with front matter"] = no_matter
        for error, draft in cases.items():
            with self.subTest(error=error):
                code, reply = self.write(draft)
                self.assertEqual(code, 1)
                self.assertIn(error, reply["error"])
                self.assertFalse(self.out.exists())

    def test_a_link_with_a_label_or_heading_still_names_its_entity(self):
        code, reply = self.write(self.draft(body="See [[speech-queue|the queue]] and [[mac-voice#Components]]."))
        self.assertEqual(code, 0, reply)
        self.assertEqual(reply["entities"], ["mac-voice", "speech-queue"])


if __name__ == "__main__":
    unittest.main()
