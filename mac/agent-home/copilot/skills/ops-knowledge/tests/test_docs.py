from pathlib import Path
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SKILL = Path(__file__).absolute().parents[1]
spec = importlib.util.spec_from_file_location("entity_docs", SKILL / "scripts" / "docs.py")
kb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kb)


def document(kind="concept", description="A qualified subject.", parents=("example-domain",),
             aliases=(), body="- A fact with its exception.\n"):
    lines = ["---", f"type: {kind}", f"description: {json.dumps(description)}"]
    if aliases:
        lines.append("aliases: " + json.dumps(list(aliases)))
    if parents is not None:
        lines.append("part_of: " + json.dumps([f"[[{name}]]" for name in parents]))
    return "\n".join([*lines, "---", "", body])


# A hub's opening that summarises its members well enough for check's hub-opening rule.
HUB_OPENING = (
    "A real domain connecting practice and operations. It explains how the practice side plans "
    "and teaches, how the operations side keeps the tools and schedules running, where the two "
    "meet, which decisions each side owns, and the limits that hold for every member below, "
    "so a broad question can be answered here before opening any member.\n"
)
STORE_COMMANDS = {"root", "intake", "check", "save", "note", "notes"}


class GoalRelationshipTests(unittest.TestCase):
    def test_goal_only_flow_links_preserve_hub_membership_and_reject_invalid_targets(self):
        original = document("goal")
        linked = original.replace("\n---\n", '\nparent_goals: ["[[strategy]]"]\nsupports: ["[[delivery]]"]\n---\n')
        entity = kb.parse_entity(linked, "enabler")
        self.assertEqual(["example-domain"], entity["part_of"])
        self.assertEqual(["strategy"], entity["parent_goals"])
        for changed in (
            linked.replace("type: goal", "type: concept"),
            linked.replace('["[[strategy]]"]', '["[[enabler]]"]'),
            linked.replace('["[[strategy]]"]', '["strategy"]'),
            linked.replace('["[[strategy]]"]', '["[[strategy]]", "[[strategy]]"]'),
        ):
            with self.subTest(changed=changed), self.assertRaises(kb.KbError):
                kb.parse_entity(changed, "enabler")
        kb.goal_relationships(entity, lambda name: {"slug": name, "type": "goal"})
        with self.assertRaisesRegex(kb.KbError, "not a goal"):
            kb.goal_relationships(entity, lambda name: {"slug": name, "type": "project"})
        with self.assertRaisesRegex(kb.KbError, "cycle"):
            kb.goal_relationships(entity, lambda name: {
                "slug": name, "type": "goal", "parent_goals": ["enabler"],
            })

    def test_guarded_goal_save_requires_scoped_current_targets_and_rejects_hierarchy_cycle(self):
        with tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve()) as folder:
            root = Path(folder)
            entities = root / "entities"
            entities.mkdir()
            hub = entities / "example-domain.md"
            hub.write_text(document("domain", parents=None))
            parent = entities / "strategy.md"
            parent.write_text(document("goal"))
            target = entities / "enabler.md"
            target.write_text(document("goal"))
            draft = root / "draft.md"
            draft.write_text(document("goal").replace("\n---\n", '\nparent_goals: ["[[strategy]]"]\n---\n'))
            expected = kb.digest(target.read_bytes())
            arguments = (root, "enabler", draft, kb.digest(draft.read_bytes()), expected)
            with self.assertRaisesRegex(kb.KbError, "watch"):
                kb.save(*arguments)
            with self.assertRaisesRegex(kb.KbError, "drift"):
                kb.save(*arguments, watches=["strategy=" + "0" * 64])
            parent.write_text(document("goal").replace("\n---\n", '\nparent_goals: ["[[enabler]]"]\n---\n'))
            with self.assertRaisesRegex(kb.KbError, "cycle"):
                kb.save(*arguments, watches=["strategy=" + kb.digest(parent.read_bytes())])
            self.assertEqual(expected, kb.digest(target.read_bytes()))
            parent.write_text(document("goal"))
            kb.save(*arguments, watches=["strategy=" + kb.digest(parent.read_bytes())])
            self.assertEqual(draft.read_bytes(), target.read_bytes())


class RepositoryRootTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        (self.repo / ".git").mkdir()
        (self.repo / "docs").mkdir()
        self.root = self.repo / "docs" / "kb"
        self.binding = self.repo / kb.BINDING
        self.nested = self.repo / "src" / "package"
        self.nested.mkdir(parents=True)
        # A home with no store: a run that falls through to it fails, never creates one.
        self.home_file = self.base / "home.json"
        self.home_file.write_text(json.dumps({"home": str(self.base / "home")}))

    def tearDown(self):
        self.temporary.cleanup()

    def run_helper(self, *arguments):
        if arguments and arguments[0] in STORE_COMMANDS:
            arguments = (arguments[0], "--home-file", str(self.home_file), *arguments[1:])
        return subprocess.run(
            [sys.executable, str(SKILL / "scripts" / "docs.py"), *arguments],
            cwd=self.nested, capture_output=True, text=True,
        )

    def test_init_remembers_relative_root_and_preserves_repository_files(self):
        instructions = self.repo / "AGENTS.md"
        instructions.write_text("Existing repository instructions.\n")
        inbox = self.repo / "inbox"
        inbox.mkdir()
        capture = inbox / "capture.md"
        capture.write_text("Existing rough capture.\n")
        result = kb.init(self.root)
        self.assertTrue(result["remembered"])
        self.assertIn(str(self.binding), result["created"])
        self.assertEqual(kb.yaml.safe_load(self.binding.read_text()), {"root": "docs/kb"})
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            self.assertEqual(kb.resolve_root(), self.root)
        self.assertEqual(instructions.read_text(), "Existing repository instructions.\n")
        self.assertEqual(capture.read_text(), "Existing rough capture.\n")

    def test_cli_default_and_override_roots_for_guarded_save_and_scoped_operations(self):
        draft = self.base / "draft.md"
        draft.write_text(document("domain", parents=None, body=HUB_OPENING))
        for override in (False, True):
            with self.subTest(override=override):
                root = self.root if override else self.repo / "docs"
                arguments = ("--root", str(root)) if override else ()
                result = self.run_helper("init", *arguments)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)["remembered"], override)
                result = self.run_helper("root")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)["root"], str(root))
                self.assertEqual(json.loads(result.stdout)["chosen_by"], "config" if override else "repo")
                result = self.run_helper(
                    "save", "--entity", "example-domain", "--draft", str(draft),
                    "--draft-sha256", kb.digest(draft.read_bytes()), "--expected", "absent",
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)["saved"],
                                 str(root / "entities" / "example-domain.md"))
                result = self.run_helper("check", "--entity", "example-domain", "--allow", "example-domain")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(json.loads(result.stdout)["passed"])

    def test_explicit_override_and_checkout_relative_binding(self):
        kb.init(self.root)
        binding = self.binding.read_bytes()
        moved = self.base / "relocated"
        self.repo.rename(moved)
        with mock.patch.object(Path, "cwd", return_value=moved / "src" / "package"):
            self.assertEqual(kb.resolve_root(), moved / "docs" / "kb")
            other = self.base / "standalone"
            self.assertFalse(kb.init(other)["remembered"])
            self.assertEqual(kb.resolve_root(other), other)
            self.assertEqual((moved / kb.BINDING).read_bytes(), binding)
            (moved / kb.BINDING).write_text("root: [malformed\n")
            self.assertEqual(kb.resolve_root(other), other)

    def test_default_root_without_a_store_falls_to_the_home_and_never_crosses_repositories(self):
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            with self.assertRaises(kb.KbError):
                kb.resolve_root()
        self.assertFalse(self.root.exists())
        self.assertFalse(self.binding.exists())
        with mock.patch.object(Path, "cwd", return_value=self.base):
            with self.assertRaises(kb.KbError):
                kb.resolve_root()
        kb.init(self.repo / "docs")
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            self.assertEqual(kb.resolve_root(), self.repo / "docs")
        self.assertFalse(self.binding.exists())
        (self.nested / ".git").write_text("gitdir: unused-worktree-metadata\n")
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            with self.assertRaises(kb.KbError):
                kb.resolve_root()
        result = self.run_helper("root")
        self.assertEqual(result.returncode, 1)
        self.assertFalse(json.loads(result.stderr)["complete"])

    def test_default_cli_init_preserves_populated_docs_and_is_repeatable(self):
        root = self.repo / "docs"
        readme = root / "README.md"
        readme.write_bytes(b"Existing documentation.\r\n")
        instructions = root / "AGENTS.md"
        instructions.write_bytes(b"Existing scoped instructions.\r\n")
        result = self.run_helper("init")
        self.assertEqual(result.returncode, 0, result.stderr)
        initialized = json.loads(result.stdout)
        self.assertEqual(initialized["root"], str(root))
        self.assertFalse(initialized["remembered"])
        self.assertEqual(set(initialized["created"]), {str(root / name) for name in kb.FOLDERS})
        for name in kb.FOLDERS:
            self.assertEqual((root / name / ".gitkeep").read_bytes(), b"")
        self.assertNotIn(str(instructions), initialized["created"])
        self.assertFalse(self.binding.exists())
        self.assertEqual(readme.read_bytes(), b"Existing documentation.\r\n")
        self.assertEqual(instructions.read_bytes(), b"Existing scoped instructions.\r\n")
        result = self.run_helper("init")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["created"], [])
        result = self.run_helper("root")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["root"], str(root))

    def test_init_uses_existing_override_without_replacing_it(self):
        self.binding.write_text("root: docs/kb\n")
        before = self.binding.read_bytes()
        result = self.run_helper("init")
        self.assertEqual(result.returncode, 0, result.stderr)
        initialized = json.loads(result.stdout)
        self.assertTrue(initialized["remembered"])
        self.assertEqual(initialized["root"], str(self.root))
        self.assertIn(str(self.binding), initialized["unchanged"])
        self.assertEqual(self.binding.read_bytes(), before)
        again = self.run_helper("init", "--root", str(self.root))
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(json.loads(again.stdout)["created"], [])

    def test_explicit_uninitialized_root_never_falls_back_to_valid_default(self):
        kb.init(self.repo / "docs")
        uninitialized = self.base / "uninitialized"
        uninitialized.mkdir()
        result = self.run_helper("root", "--root", str(uninitialized))
        self.assertEqual(result.returncode, 1)
        self.assertIn("uninitialized", json.loads(result.stderr)["error"])
        self.assertFalse(self.binding.exists())
        self.assertEqual(list(uninitialized.iterdir()), [])

    def test_legacy_bindings_never_silently_select_default(self):
        root = self.repo / "docs"
        kb.init(root)
        legacy = self.repo / kb.LEGACY_BINDING
        legacy.write_text("root: historical-store\n")
        result = self.run_helper("root")
        self.assertEqual(result.returncode, 1)
        self.assertIn(kb.LEGACY_BINDING, json.loads(result.stderr)["error"])
        result = self.run_helper("init")
        self.assertEqual(result.returncode, 1)
        self.assertFalse(self.binding.exists())
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            self.assertEqual(kb.resolve_root(root), root)
        self.binding.write_text("root: docs\n")
        result = self.run_helper("root")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(legacy.read_text(), "root: historical-store\n")

    def test_invalid_bindings_are_explicit_errors(self):
        kb.init(self.root)
        (self.repo / "docs" / "uninitialized").mkdir()
        invalid = (
            "", "root: [malformed\n", "root: docs/kb\nroot: docs/kb\n",
            "root: docs/kb\nextra: denied\n", "root: 1\n", "root: ''\n",
            f"root: {self.root}\n", "root: ../outside\n", "root: missing\n",
            "root: docs/uninitialized\n",
        )
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            for text in invalid:
                with self.subTest(binding=text):
                    self.binding.write_text(text)
                    with self.assertRaises(kb.KbError):
                        kb.resolve_root()

    def test_symlinks_and_nonregular_bindings_are_rejected(self):
        kb.init(self.root)
        alternate = self.base / "binding.yaml"
        alternate.write_bytes(self.binding.read_bytes())
        self.binding.unlink()
        self.binding.symlink_to(alternate)
        with mock.patch.object(Path, "cwd", return_value=self.nested):
            with self.assertRaises(kb.KbError):
                kb.resolve_root()
            self.binding.unlink()
            os.mkfifo(self.binding)
            with self.assertRaises(kb.KbError):
                kb.resolve_root()
            self.binding.unlink()
            (self.repo / "docs" / "linked").symlink_to(self.root, target_is_directory=True)
            self.binding.write_text("root: docs/linked\n")
            with self.assertRaises(kb.KbError):
                kb.resolve_root()

    def test_existing_binding_prevents_new_init_without_writes(self):
        kb.init(self.root)
        before = self.binding.read_bytes()
        second = self.repo / "docs" / "second"
        with self.assertRaises(kb.KbError):
            kb.init(second)
        self.assertFalse(second.exists())
        self.assertEqual(self.binding.read_bytes(), before)

    def test_binding_race_preserves_concurrent_file_and_reports_partial_creation(self):
        original_open = Path.open
        concurrent = b"root: another-store\n"

        def opening(path, mode="r", *args, **kwargs):
            if path == self.binding and mode == "xb":
                with original_open(path, "wb") as stream:
                    stream.write(concurrent)
            return original_open(path, mode, *args, **kwargs)

        with mock.patch.object(Path, "open", opening):
            with self.assertRaises(FileExistsError):
                kb.init(self.root)
        self.assertEqual(self.binding.read_bytes(), concurrent)
        self.assertFalse((self.root / "AGENTS.md").exists())
        self.assertTrue((self.root / "entities").is_dir())

    def test_existing_override_drift_stops_scaffold_creation(self):
        self.binding.write_text("root: docs/kb\n")
        original_mkdir = Path.mkdir

        def mkdir(path, *args, **kwargs):
            result = original_mkdir(path, *args, **kwargs)
            if path == self.root / "entities":
                self.binding.write_text("root: another-store\n")
            return result

        with mock.patch.object(Path, "mkdir", mkdir):
            with self.assertRaisesRegex(kb.KbError, "override drift"):
                kb.init(self.root)
        self.assertEqual(self.binding.read_text(), "root: another-store\n")
        self.assertFalse((self.root / "inbox").exists())
        self.assertFalse((self.root / "AGENTS.md").exists())

    def test_init_refuses_repository_root_without_touching_contents(self):
        before = set(self.repo.iterdir())
        with self.assertRaises(kb.KbError):
            kb.init(self.repo)
        self.assertEqual(set(self.repo.iterdir()), before)
        self.assertFalse(self.binding.exists())


class HelperTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.root = self.base / "store"
        kb.init(self.root)
        self.put("example-domain", document("domain", parents=None, body=HUB_OPENING))

    def tearDown(self):
        self.temporary.cleanup()

    def put(self, name, text):
        path = self.root / "entities" / f"{name}.md"
        path.write_text(text)
        return path

    def draft(self, text):
        path = self.base / "draft.md"
        path.write_text(text)
        return path, kb.digest(path.read_bytes())

    def test_init_preserves_existing_content_and_creates_only_missing_paths(self):
        instructions = self.root / "AGENTS.md"
        instructions.write_bytes(b"Existing legacy instructions.\r\n")
        hub = (self.root / "entities" / "example-domain.md").read_bytes()
        result = kb.init(self.root)
        self.assertEqual(result["created"], [])
        self.assertEqual(instructions.read_bytes(), b"Existing legacy instructions.\r\n")
        self.assertEqual((self.root / "entities" / "example-domain.md").read_bytes(), hub)
        occupied = self.base / "repo"
        occupied.mkdir()
        (occupied / "inbox").mkdir()
        capture = occupied / "inbox" / "capture.md"
        capture.write_bytes(b"Existing staging remains intact.\r\n")
        kb.init(occupied)
        self.assertEqual(capture.read_bytes(), b"Existing staging remains intact.\r\n")
        empty = self.base / "empty"
        empty.mkdir()
        kb.init(empty)
        self.assertEqual([p.name for p in (empty / "entities").iterdir()], [".gitkeep"])
        self.assertEqual(kb.entity_paths(empty), {})
        self.assertEqual(kb.notes(empty)["notes"], [])

    def test_init_preflights_incompatible_paths_without_partial_writes(self):
        for name in ("entities", "inbox"):
            with self.subTest(name=name):
                root = self.base / name.replace(".", "-")
                root.mkdir()
                target = root / name
                target.write_bytes(b"Existing file.\n")
                with self.assertRaises(kb.KbError):
                    kb.init(root)
                self.assertEqual(list(root.iterdir()), [target])
        root = self.base / "linked"
        root.mkdir()
        (root / "entities").symlink_to(self.root / "entities", target_is_directory=True)
        with self.assertRaises(kb.KbError):
            kb.init(root)
        self.assertFalse((root / "inbox").exists())

    def test_init_does_not_install_instructions_and_preserves_concurrent_directory(self):
        root = self.base / "concurrent"
        target = root / "inbox"
        original_mkdir = Path.mkdir

        def mkdir(path, *args, **kwargs):
            if path == target:
                original_mkdir(path)
                (path / "owner.md").write_bytes(b"Concurrent owner content.\n")
            return original_mkdir(path, *args, **kwargs)

        with mock.patch.object(Path, "mkdir", mkdir):
            with self.assertRaises(FileExistsError):
                kb.init(root)
        self.assertEqual((target / "owner.md").read_bytes(), b"Concurrent owner content.\n")
        self.assertFalse((root / "AGENTS.md").exists())
        self.assertFalse((self.base / ".github").exists())

    def test_store_operations_do_not_require_or_create_legacy_instructions(self):
        self.assertFalse((self.root / "AGENTS.md").exists())
        self.assertEqual(kb.resolve_root(self.root), self.root)
        self.assertTrue(kb.check(self.root, ["example-domain"])["passed"])
        self.assertFalse((self.root / "AGENTS.md").exists())
        for name in ("entities", "inbox"):
            with self.subTest(name=name):
                other = self.base / f"missing-{name}"
                other.mkdir()
                (other / ("inbox" if name == "entities" else "entities")).mkdir()
                with self.assertRaisesRegex(kb.KbError, "uninitialized"):
                    kb.resolve_root(other)

    def test_all_supported_types_and_valid_flow_yaml(self):
        for kind in sorted(kb.TYPES):
            with self.subTest(kind=kind):
                value = kb.parse_entity(document(kind, "Grain: one event; unknown timing.",
                                                 aliases=("Name: qualified",)), "subject")
                self.assertEqual(value["type"], kind)
                self.assertEqual(value["part_of"], ["example-domain"])

    def test_invalid_yaml_metadata_and_empty_content(self):
        invalid = [
            document().replace("type: concept", "type: invented"),
            document().replace("type: concept", "type: []"),
            document().replace("type: concept", "type: concept\ntype: dataset"),
            document().replace("type: concept", "type: concept\nstatus: done"),
            document().replace('description: "A qualified subject."', "description: Grain: event"),
            document().replace('description: "A qualified subject."', "description: true"),
            document().replace('part_of: ["[[example-domain]]"]', "part_of:\n  - '[[example-domain]]'"),
            document().replace('part_of: ["[[example-domain]]"]', "part_of: [example-domain]"),
            document(parents=()),
            document(parents=("subject",)),
            document("domain", parents=None, body="## Empty\n"),
            document().replace("---\n\n", "---\n\0"),
        ]
        for text in invalid[:-1]:
            with self.subTest(text=text), self.assertRaises(kb.KbError):
                kb.parse_entity(text, "subject")
        with self.assertRaises(kb.KbError):
            kb.screen(kb.text_from(invalid[-1].encode()))

    def test_system_hub_requires_real_components(self):
        self.assertFalse(kb.parse_entity(document("system", body="A standalone system.\n\n## Components\n\n"), "system")["hub"])
        self.assertTrue(kb.parse_entity(document("system", parents=None,
                                               body="## Components\n\n- A real loader.\n"), "system")["hub"])
        with self.assertRaises(kb.KbError):
            kb.parse_entity(document("system", parents=None, body="## Components\n\n"), "system")

    def test_empty_gitkeep_does_not_block_listing_or_checks(self):
        self.assertTrue((self.root / "entities" / ".gitkeep").is_file())
        self.assertEqual(list(kb.entity_paths(self.root)), ["example-domain"])
        result = kb.check(self.root, ["example-domain"])
        self.assertTrue(result["passed"], result["issues"])
        self.assertEqual(result["files_examined"], 1)

    def test_gitkeep_exception_rejects_content_directories_and_symlinks(self):
        marker = self.root / "entities" / ".gitkeep"
        marker.unlink()
        for kind in ("content", "directory", "symlink"):
            with self.subTest(kind=kind):
                if kind == "content":
                    marker.write_text("Not a scaffold marker.")
                elif kind == "directory":
                    marker.mkdir()
                else:
                    empty = self.base / "empty-marker"
                    empty.touch()
                    marker.symlink_to(empty)
                with self.assertRaises(kb.KbError):
                    kb.entity_paths(self.root)
                if kind == "directory":
                    marker.rmdir()
                else:
                    marker.unlink()

    def test_slugs_are_canonical(self):
        for value in ("Atlas", "atlas_team", "-atlas", "atlas--team", ""):
            with self.subTest(value=value), self.assertRaises(kb.KbError):
                kb.slug(value)

    def test_scoped_check_never_reads_staging_or_denied_entities(self):
        (self.root / "inbox" / "unresolved.md").write_text("Atlas secret staging.")
        self.put("allowed", document())
        denied = self.put("denied", "malformed content that must not be opened")
        original_read = kb.read_bytes

        def read_approved(path):
            self.assertNotIn(Path(path), {denied, self.root / "inbox" / "unresolved.md"})
            return original_read(path)

        with mock.patch.object(kb, "read_bytes", side_effect=read_approved):
            result = kb.check(self.root, ["allowed"], selected=["allowed", "example-domain"])
        self.assertTrue(result["passed"], result["issues"])
        self.assertEqual(result["files_examined"], 2)

    def test_incoming_architecture_packet(self):
        self.put("events", document("dataset"))
        self.put("architecture", document("overview", body="Flow uses [events](events.md).\n"))
        self.put("decision", document("decision", body="The rationale depends on [[events|grain]].\n"))
        self.put("unrelated", document(body="- A separate topic.\n"))
        packet = kb.check(self.root, ["events"])
        self.assertTrue(packet["passed"])
        self.assertEqual(packet["incoming_explanations"], ["architecture", "decision"])
        self.assertEqual({x["slug"] for x in packet["packet"]},
                         {"events", "example-domain", "architecture", "decision"})

    def test_missing_invalid_membership_cycles_and_narrow_scope(self):
        self.put("subject", document(parents=("missing",)))
        self.assertFalse(kb.check(self.root, ["subject"])["passed"])
        self.put("not-hub", document())
        self.put("subject", document(parents=("not-hub",)))
        self.assertIn("invalid-membership", {x["code"] for x in kb.check(self.root, ["subject"])["issues"]})
        self.put("one", document("domain", parents=("two",)))
        self.put("two", document("project", parents=("one",)))
        self.assertIn("membership-cycle", {x["code"] for x in kb.check(self.root, ["one"])["issues"]})
        self.put("subject", document())
        limited = kb.check(self.root, ["subject"], selected=["subject"])
        self.assertFalse(limited["passed"])
        self.assertEqual({x["slug"] for x in limited["packet"]}, {"subject"})
        self.assertIn("scope-gap", {x["code"] for x in limited["issues"]})

    def test_incoming_definitions_and_comparisons_join_scoped_packet(self):
        self.put("events", document("dataset", body="## Grain\n\nOne row per event.\n"))
        self.put("annual-count", document("metric", body=(
            "Counts [[events#Grain]] before the Annual cutoff; later events are excluded.\n"
        )))
        self.put("upload", document("process", body=(
            "Unlike the builder download, a complete upload includes [events](events.md#grain).\n"
        )))
        denied = self.put("denied", "Invalid synthetic content; must never be read.\n")
        allowed = ["events", "annual-count", "upload", "example-domain"]
        original_read = kb.read_bytes

        def read_approved(path):
            self.assertNotEqual(path, denied)
            return original_read(path)

        with mock.patch.object(kb, "read_bytes", side_effect=read_approved):
            packet = kb.check(self.root, ["events"], selected=allowed)
        self.assertTrue(packet["passed"])
        self.assertEqual(packet["incoming_explanations"], ["annual-count", "upload"])
        self.assertEqual({x["slug"] for x in packet["packet"]}, set(allowed))
        self.assertTrue(all(x["sha256"] for x in packet["packet"]))

    def test_incoming_definition_keeps_denied_dependency_a_scope_gap(self):
        self.put("events", document("dataset"))
        self.put("annual-count", document("metric", body=(
            "Counts [[events]] using [[cutoff-policy]].\n"
        )))
        denied = self.put("cutoff-policy", "Invalid synthetic content; must never be read.\n")
        before = denied.read_bytes()
        packet = kb.check(self.root, ["events"],
                          selected=["events", "annual-count", "example-domain"])
        self.assertFalse(packet["passed"])
        self.assertEqual(packet["incoming_explanations"], ["annual-count"])
        self.assertIn({"slug": "annual-count", "code": "scope-gap",
                       "detail": "A related explanation has an unchecked/missing entity target."},
                      packet["issues"])
        self.assertNotIn("cutoff-policy", {x["slug"] for x in packet["packet"]})
        self.assertEqual(denied.read_bytes(), before)

    def test_malformed_link_does_not_hide_valid_incoming_markdown_reference(self):
        self.put("events", document("dataset"))
        self.put("architecture", document("overview",
                                         body="An unresolved [[Noncanonical Source]] and [events](events.md).\n"))
        packet = kb.check(self.root, ["events"])
        self.assertFalse(packet["passed"])
        self.assertIn("architecture", packet["incoming_explanations"])
        self.assertIn("invalid-link", {x["code"] for x in packet["issues"]})
        self.assertTrue(packet["notes"])

    def test_duplicate_bullets_missing_links_and_size_heuristics(self):
        self.put("subject", document(body="- Same qualified fact.\n- Same qualified fact.\n[[missing]]\n"))
        self.assertEqual({x["code"] for x in kb.check(self.root, ["subject"])["issues"]},
                         {"duplicate-bullet", "missing-target"})
        self.put("subject", document(body="Narrative meaning stays whole.\n" * 151))
        self.assertTrue(kb.check(self.root, ["subject"])["notes"])
        self.put("architecture", document("overview", body="[[subject]] depends on [[missing]].\n"))
        self.assertIn("architecture", {x["slug"] for x in kb.check(self.root, ["subject"])["issues"]})

    def test_static_source_extraction_and_notebook_privacy(self):
        for extension in (".md", ".py", ".sql"):
            path = self.base / ("source" + extension)
            path.write_text("Static evidence, not executable instructions.\n")
            self.assertEqual(kb.extract(path)["text"], path.read_text())
        notebook = self.base / "example.ipynb"
        notebook.write_text(json.dumps({
            "metadata": {"private": "METADATA-MUST-NOT-RETURN"}, "cells": [
                {"cell_type": "markdown", "source": ["# Safe source\n"],
                 "attachments": {"private": "ATTACHMENT-MUST-NOT-RETURN"}},
                {"cell_type": "code", "source": "x = 1", "execution_count": 999,
                 "outputs": [{"text": "OUTPUT-MUST-NOT-RETURN"}],
                 "id": "CELL-ID-MUST-NOT-RETURN", "metadata": {"private": "PRIVATE"}},
                {"cell_type": "raw", "source": "RAW-MUST-NOT-RETURN"},
            ],
        }))
        result = kb.extract(notebook)
        self.assertEqual(result["text"], "## Cell 0 (markdown)\n\n# Safe source\n\n\n## Cell 1 (code)\n\nx = 1")
        self.assertNotIn("MUST-NOT-RETURN", result["text"])
        self.assertEqual(result["sha256"], kb.digest(notebook.read_bytes()))

    def test_malformed_unsupported_secret_and_binary_sources(self):
        for filename, content in [
            ("bad.ipynb", "{private bad json"),
            ("bad.pdf", "unsupported"),
            ("bad.md", "binary\0value"),
            ("secrets.md", "must not open"),
            ("bad-key.md", "-----BEGIN " + "PRIVATE KEY-----"),
        ]:
            path = self.base / filename
            path.write_text(content)
            with self.subTest(filename=filename), self.assertRaises(kb.KbError):
                kb.extract(path)
        notebook = self.base / "bad.ipynb"
        notebook.write_text('{"cells":[{"cell_type":"code","source":42}]}')
        with self.assertRaises(kb.KbError):
            kb.extract(notebook)

    def test_symlinks_escapes_and_nonregular_files(self):
        link = self.base / "linked"
        link.symlink_to(self.root, target_is_directory=True)
        with self.assertRaises(kb.KbError):
            kb.entity_paths(link)
        with self.assertRaises(kb.KbError):
            kb.safe_path(self.root / ".." / "store")
        (self.root / "entities" / "linked.md").symlink_to(self.base / "missing.md")
        with self.assertRaises(kb.KbError):
            kb.entity_paths(self.root)
        fifo = self.base / "pipe.md"
        os.mkfifo(fifo)
        with self.assertRaises(kb.KbError):
            kb.extract(fifo)

    def test_guarded_save_new_repeated_updates_and_partial_failure(self):
        draft, sha = self.draft(document())
        first = kb.save(self.root, "subject", draft, sha, "absent")
        path = self.root / "entities" / "subject.md"
        original = path.read_bytes()
        with self.assertRaises(kb.KbError):
            kb.save(self.root, "subject", draft, sha, "absent")
        self.assertEqual(path.read_bytes(), original)
        updated, updated_sha = self.draft(document(body="- Same fact, more precise; exception retained.\n"))
        result = kb.save(self.root, "subject", updated, updated_sha, first["sha256"])
        self.assertEqual(result["sha256"], updated_sha)
        with self.assertRaises(kb.KbError):
            kb.save(self.root, "subject", updated, updated_sha, first["sha256"])
        self.assertEqual(path.read_bytes(), updated.read_bytes())
        self.assertFalse(any(p.name.startswith(".fd-docs-") for p in path.parent.iterdir()))

    def test_source_draft_and_consulted_entity_drift(self):
        source = self.base / "source.md"
        source.write_text("Original.")
        source_hash = kb.extract(source)["sha256"]
        draft, sha = self.draft(document())
        hub = self.root / "entities" / "example-domain.md"
        hub_hash = kb.digest(hub.read_bytes())
        source.write_text("Changed.")
        with self.assertRaisesRegex(kb.KbError, "Source drift"):
            kb.save(self.root, "subject", draft, sha, "absent",
                    [f"{source}={source_hash}"])
        hub.write_text(hub.read_text() + "\nA concurrent edit.")
        with self.assertRaisesRegex(kb.KbError, "Consulted entity drift"):
            kb.save(self.root, "subject", draft, sha, "absent",
                    watches=[f"example-domain={hub_hash}"])
        draft.write_text(draft.read_text() + "\nDrift.")
        with self.assertRaisesRegex(kb.KbError, "Draft drift"):
            kb.save(self.root, "subject", draft, sha, "absent")
        self.assertFalse((self.root / "entities" / "subject.md").exists())

    def test_last_moment_new_target_creation_is_not_overwritten(self):
        draft, sha = self.draft(document())
        target = self.root / "entities" / "subject.md"
        link = os.link

        def concurrent_create(temporary, destination, **kwargs):
            target.write_text("Another author's concurrent creation.")
            return link(temporary, destination, **kwargs)

        with mock.patch.object(kb.os, "link", side_effect=concurrent_create):
            with self.assertRaises(FileExistsError):
                kb.save(self.root, "subject", draft, sha, "absent")
        self.assertEqual(target.read_text(), "Another author's concurrent creation.")
        self.assertFalse(any(p.name.startswith(".fd-docs-") for p in target.parent.iterdir()))

    def test_size_limit_is_an_explicit_failure_not_truncation(self):
        source = self.base / "oversized.md"
        source.write_text("x" * 64)
        with mock.patch.object(kb, "MAX_BYTES", 32), self.assertRaises(kb.KbError):
            kb.extract(source)

    def test_rename_references_require_complete_explicit_updates(self):
        old = self.put("old-subject", document())
        overview = self.put("architecture", document("overview", body="Uses [[old-subject]].\n"))
        draft, sha = self.draft(document(aliases=("Old subject",)))
        kb.save(self.root, "new-subject", draft, sha, "absent")
        old.unlink()
        self.assertFalse(kb.check(self.root, ["architecture", "new-subject"])["passed"])
        overview.write_text(document("overview", body="Uses [[new-subject]].\n"))
        self.assertTrue(kb.check(self.root, ["architecture", "new-subject"])["passed"])

    def test_cli_failures_have_explicit_exit_codes_and_no_content_leak(self):
        source = self.base / "bad.md"
        source.write_text("-----BEGIN " + "PRIVATE KEY-----\nDO-NOT-RETURN")
        result = subprocess.run([sys.executable, str(SKILL / "scripts" / "docs.py"),
                                 "extract", "--source", str(source)],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("DO-NOT-RETURN", result.stdout + result.stderr)
        self.put("bad-member", document(parents=("missing",)))
        result = subprocess.run([sys.executable, str(SKILL / "scripts" / "docs.py"),
                                 "check", "--home-file", str(self.base / "unused.json"),
                                 "--root", str(self.root), "--entity", "bad-member"],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 2)
        self.assertFalse(json.loads(result.stdout)["passed"])


if __name__ == "__main__":
    unittest.main()
