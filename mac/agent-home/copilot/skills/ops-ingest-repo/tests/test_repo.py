"""ops-ingest-repo's helper on scratch git repos: the inventory, the grouping, the watermark, the ledger,
and the PR path through recorded gh JSON (tests/fixtures/), never the network."""

from pathlib import Path
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import unittest.mock
from types import SimpleNamespace

SKILL = Path(__file__).absolute().parents[1]
HELPER = SKILL / "scripts" / "repo.py"
HANDOFF = SKILL.parent / "ops-ingest-handoff" / "scripts" / "handoff.py"
FIXTURES = SKILL / "tests" / "fixtures"
spec = importlib.util.spec_from_file_location("ingest_repo", HELPER)
repo_py = importlib.util.module_from_spec(spec)
spec.loader.exec_module(repo_py)

BASE_DAY = "2026-11-20T09:00:00+00:00"
DAY = "2026-11-21T{}:00+00:00"


class RepoTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.base = Path(self.temporary.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        self.store = self.base / "store"
        for folder in ("entities", "activity", "inbox", "archive"):
            (self.store / folder).mkdir(parents=True)
        self.state = self.base / "gh"
        self.state.mkdir()
        self.environment = unittest.mock.patch.dict(os.environ, {"FAKE_GH": str(self.state)})
        self.environment.start()
        self.addCleanup(self.environment.stop)
        self.gh = self.base / "bin" / "gh"
        self.gh.parent.mkdir()
        self.gh.write_text(f'#!/bin/sh\nexec "{sys.executable}" -I "{FIXTURES / "fake_gh.py"}" "$@"\n')
        self.gh.chmod(0o755)
        self.ledger = self.base / "ledgers" / "example.json"
        self.ledger.parent.mkdir()
        self.plans = 0
        self.build_history()

    def tearDown(self):
        self.temporary.cleanup()

    def git(self, *arguments, date=None):
        environment = {**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid",
                       "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.invalid"}
        if date:
            environment.update(GIT_AUTHOR_DATE=date, GIT_COMMITTER_DATE=date)
        return subprocess.run(["git", *arguments], cwd=self.repo, env=environment, capture_output=True,
                              text=True, check=True).stdout.strip()

    def commit(self, files, message, date):
        for name, text in files.items():
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(text) if isinstance(text, bytes) else path.write_text(text)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message, date=date)
        return self.git("rev-parse", "HEAD")

    def build_history(self):
        self.oids = {}
        self.oids["base"] = self.commit({"app/readme.md": "The app.\n", "other/tool.py": "x = 1\n"},
                                        "Docs: start", BASE_DAY)
        self.oids["item1"] = self.commit({"app/queue.py": "def play(): pass\n"},
                                         "Speech: one player\n\nItem: spec:one-player", DAY.format("08:00"))
        self.oids["topic1"] = self.commit({"app/x.py": "a = 1\n"}, "Mac: a stray fix", DAY.format("08:30"))
        self.oids["item2"] = self.commit({"app/queue.py": "def play(): return 1\n"},
                                         "Speech: tidy\n\nItem: spec:one-player", DAY.format("09:00"))
        self.oids["topic2"] = self.commit({"app/x.py": "a = 2\n"}, "Mac: a second fix", DAY.format("09:30"))
        self.oids["merge13"] = self.commit({"other/tool.py": "x = 2\n"}, "Other: tool", DAY.format("09:40"))
        self.git("checkout", "-q", "-b", "cache")
        self.oids["branch12"] = self.commit({"app/cache.py": "CACHE = {}\n"}, "Add the reply cache",
                                            DAY.format("10:30"))
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "--no-ff", "-m", "Merge pull request #12", "cache", date=DAY.format("12:00"))
        self.oids["merge12"] = self.git("rev-parse", "HEAD")
        self.oids["plain"] = self.commit({"app/x.py": "a = 3\n"}, "fix the thing", DAY.format("13:00"))
        # Not eligible: a symlink, a binary, a secret's name, and the repo's own store.
        (self.repo / "app" / "pointer").symlink_to("readme.md")
        for folder in ("entities", "inbox"):
            (self.repo / "docs" / folder).mkdir(parents=True)
        self.oids["store"] = self.commit({
            "app/logo.png": b"\x89PNG\0\0data", "app/.env": "TOKEN=not-real\n",
            "docs/entities/thing.md": "---\ntype: system\n---\nA thing.\n",
            "docs/inbox/.gitkeep": "",
        }, "Assets: logo and store", DAY.format("13:30"))
        self.oids["unfetched"] = "f" * 40
        (self.state / "map.json").write_text(json.dumps(self.oids))

    def args(self, **changes):
        self.plans += 1
        values = dict(repo=str(self.repo), repository="example", scope="app", path=["app", "docs"],
                      store=str(self.store), ledger=str(self.ledger), new_ledger=not self.ledger.exists(),
                      revision="HEAD", start=None if self.ledger.exists() else self.oids["base"], github=None, no_prs=False, gh=str(self.gh),
                      out=str(self.base / f"plan-{self.plans}.json"))
        values.update(changes)
        return SimpleNamespace(**values)

    def plan(self, **changes):
        args = self.args(**changes)
        summary = repo_py.plan(args)
        return summary, json.loads(Path(args.out).read_text())

    def publish(self, plan_value, name=None, revision=None):
        """The plan's handoff, under SKILL.md's name unless another is given, naming its revision."""
        name = name or (f"repo-{plan_value['repository']}-{plan_value['scope']}-"
                        f"{plan_value['revision'][:12]}.md")
        draft = self.base / f"draft-{name}"
        stores = ", ".join(plan_value["stores"])
        draft.write_text(f"---\nstores: [{stores}]\nplaced: []\n---\n## Source\nThe example repo at "
                         f"{revision or plan_value['revision']}.\n")
        process = subprocess.run([sys.executable, str(HANDOFF), "publish", "--root", str(self.store),
                                  "--source", str(draft), "--name", name], capture_output=True, text=True)
        self.assertEqual(process.returncode, 0, process.stderr)
        result = self.base / f"publish-{name}.json"
        result.write_text(process.stdout)
        return result

    def record(self, plan_path, result_path, unreviewed=()):
        return repo_py.record(SimpleNamespace(plan=str(plan_path), publish_result=str(result_path),
                                              unreviewed=list(unreviewed)))

    def run_once(self, **changes):
        summary, plan_value = self.plan(**changes)
        result = self.publish(plan_value)
        self.record(summary["plan"], result)
        return summary, plan_value


class InventoryTests(RepoTest):
    def test_eligible_files_are_hashed_and_the_rest_only_counted(self):
        summary, plan_value = self.plan()
        self.assertEqual(sorted(plan_value["files"]), ["app/cache.py", "app/queue.py", "app/readme.md", "app/x.py"])
        self.assertEqual(plan_value["files"]["app/x.py"], repo_py.digest(b"a = 3\n"))
        self.assertEqual(summary["excluded"], {"binary": 1, "secret-like": 1, "symlink": 1, "store": 2})
        text = Path(summary["plan"]).read_text()
        for unnamed in ("logo.png", ".env", "pointer", "thing.md"):
            self.assertNotIn(unnamed, text)

    def test_the_repos_own_store_and_the_given_store_are_never_read(self):
        store = self.repo / "notes"
        for folder in ("entities", "activity", "inbox", "archive"):
            (store / folder).mkdir(parents=True)
        self.commit({"notes/readme.md": "Notes.\n", "notes/activity/n.md": "A note.\n"}, "Docs: notes",
                    DAY.format("14:00"))
        self.commit({"notes/activity/n2.md": "Another note.\n"}, "Knowledge: a note", DAY.format("14:30"))
        self.assertEqual(repo_py.store_prefixes(self.repo, store), [
            "notes/entities", "notes/activity", "notes/inbox", "notes/archive",
            "docs/entities", "docs/activity", "docs/inbox", "docs/archive"])
        summary, plan_value = self.plan(path=["app", "notes"], store=str(store), ledger=str(self.ledger),
                                        out=str(self.base / "plan-notes.json"))
        self.assertIn("notes/readme.md", plan_value["files"])
        self.assertNotIn("notes/activity/n.md", plan_value["files"])
        subjects = [c["subject"] for chunk in plan_value["groups"] for c in chunk["commits"]]
        self.assertIn("Docs: notes", subjects)
        self.assertNotIn("Knowledge: a note", subjects)  # it touched only the store's folders

    def test_names_unsafe_in_a_shell_are_counted_never_named(self):
        # Re-review 1: the session puts the plan's paths into git commands.
        self.commit({"app/$(touch pwned).py": "x = 1\n", "app/-flag.py": "y = 1\n", "app/sub/-x.md": "z\n",
                     "app/it's.md": "q\n"}, "Mac: odd names", DAY.format("14:00"))
        summary, plan_value = self.plan()
        self.assertEqual(summary["excluded"]["unsafe-name"], 4)
        text = Path(summary["plan"]).read_text()
        for name in ("pwned", "-flag", "-x.md", "it's"):
            self.assertNotIn(name, text)
        [commit] = [c for chunk in plan_value["groups"] for c in chunk["commits"] if c["subject"] == "Mac: odd names"]
        self.assertEqual((commit["paths"], commit["other"]), ([], 4))
        self.assertTrue(all(repo_py.SAFE_PATH.fullmatch(path) for path in plan_value["files"]))
        with self.assertRaisesRegex(repo_py.RepoError, "literal"):
            self.plan(path=["app/$(x)"])

    def test_unsafe_or_empty_boundaries_and_misplaced_files_are_refused(self):
        for path in (["../app"], ["/app"], ["app/*"], [":(glob)app"], ["app/./x"]):
            with self.subTest(path=path), self.assertRaises(repo_py.RepoError):
                self.plan(path=path)
        with self.assertRaisesRegex(repo_py.RepoError, "matches nothing"):
            self.plan(path=["app", "missing"])
        for changes in ({"ledger": str(self.store / "ledger.json")}, {"ledger": str(self.repo / "l.json")},
                        {"out": str(self.store / "inbox" / "plan.json")}):
            with self.subTest(changes=changes), self.assertRaisesRegex(repo_py.RepoError, "outside"):
                self.plan(**changes)
        (self.base / "linked").symlink_to(self.ledger.parent, target_is_directory=True)
        with self.assertRaisesRegex(repo_py.RepoError, "symlink"):
            self.plan(ledger=str(self.base / "linked" / "example.json"))


class GroupingTests(RepoTest):
    def test_commits_group_by_pr_then_item_then_topic_and_day(self):
        summary, plan_value = self.plan()
        groups = {chunk["key"]: chunk for chunk in plan_value["groups"]}
        self.assertEqual(sorted(groups), sorted([
            "item:spec:one-player", "topic:Mac:2026-11-21", "pr:12",
            f"commit:{self.oids['plain'][:12]}", "topic:Assets:2026-11-21"]))
        item = groups["item:spec:one-player"]
        self.assertEqual([c["oid"] for c in item["commits"]], [self.oids["item1"], self.oids["item2"]])
        self.assertEqual(item["source"],
                         f"example {self.oids['item1'][:12]}, {self.oids['item2'][:12]} (Item: spec:one-player)")
        self.assertEqual(len(groups["topic:Mac:2026-11-21"]["commits"]), 2)
        pr = groups["pr:12"]
        self.assertEqual(([c["oid"] for c in pr["commits"]], pr["source"], pr["date"]),
                         ([self.oids["branch12"]], "example PR #12", "2026-11-21"))
        self.assertEqual(groups[f"commit:{self.oids['plain'][:12]}"]["source"], f"example {self.oids['plain'][:12]}")
        self.assertEqual(plan_value["stores"], ["entities", "activity"])

    def test_a_topic_on_another_day_is_another_chunk(self):
        self.commit({"app/x.py": "a = 4\n"}, "Mac: next day", "2026-11-22T08:00:00+00:00")
        _, plan_value = self.plan()
        keys = [chunk["key"] for chunk in plan_value["groups"]]
        self.assertIn("topic:Mac:2026-11-22", keys)
        self.assertEqual(keys[-1], "topic:Mac:2026-11-22")  # oldest first


class PullRequestTests(RepoTest):
    def add_pr(self, number, merge_key, merged_at):
        listed = json.loads((FIXTURES / "pr-list.json").read_text()) + [
            {"mergeCommit": {"oid": "{{%s}}" % merge_key}, "mergedAt": merged_at, "number": number}]
        (self.state / "pr-list.json").write_text(json.dumps(listed))
        view = json.loads((FIXTURES / "pr-view-12.json").read_text())
        view.update(number=number, title=f"PR {number}", mergeCommit={"oid": "{{%s}}" % merge_key}, commits=[])
        (self.state / f"pr-view-{number}.json").write_text(json.dumps(view))

    def test_merged_prs_in_the_range_are_read_from_gh(self):
        summary, plan_value = self.plan()
        [pr] = plan_value["prs"]["prs"]
        # Its files come from git, the merge against its first parent, never gh's capped list.
        self.assertEqual((pr["number"], pr["title"], pr["paths"], pr["other"]),
                         (12, "Reply cache for replays", ["app/cache.py"], 0))
        self.assertIn("cut-off download", pr["body"])
        self.assertEqual(pr["reviews"][0]["state"], "APPROVED")
        self.assertIn("stopped stream", pr["comments"][0]["body"])
        # #13 touches only other/, #14's merge commit isn't in the revision, #9's is the start itself.
        self.assertEqual(summary["prs"], {"status": "read", "listed": 4, "read": 1})
        calls = [json.loads(line) for line in (self.state / "calls.log").read_text().splitlines()]
        self.assertEqual([call[:3] for call in calls], [["pr", "list", "--state"], ["pr", "view", "12"]])
        # The list is bounded by the range's oldest commit time less a day (its first, 2026-11-21).
        self.assertEqual(calls[0][calls[0].index("--search") + 1], "merged:>=2026-11-20")

    def test_a_rerun_never_reads_a_pr_whose_merge_commit_was_ingested(self):
        # Review 1: a PR marked merged after the last run, its merge commit already in the range.
        self.run_once()
        self.add_pr(15, "plain", "2026-11-21T15:00:00Z")
        summary, plan_value = self.plan()
        self.assertTrue(summary["nothing_new"])
        self.assertEqual(plan_value["prs"]["prs"], [])

    def test_a_pr_merged_earlier_whose_commit_arrives_later_is_read(self):
        # Review 1: merged on GitHub before the last run, its merge commit reaching main afterwards.
        self.oids["late"] = "e" * 40
        (self.state / "map.json").write_text(json.dumps(self.oids))
        self.add_pr(20, "late", "2026-11-21T12:30:00Z")
        self.run_once()
        self.git("checkout", "-q", "-b", "release")
        self.oids["late"] = self.commit({"app/side.py": "SIDE = 1\n"}, "Squashed PR 20 (#20)", DAY.format("12:30"))
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "--no-ff", "-m", "Merge release", "release", date=DAY.format("15:30"))
        (self.state / "map.json").write_text(json.dumps(self.oids))
        _, plan_value = self.plan()
        self.assertEqual([pr["number"] for pr in plan_value["prs"]["prs"]], [20])
        self.assertEqual(plan_value["prs"]["prs"][0]["paths"], ["app/side.py"])
        self.assertIn("pr:20", [chunk["key"] for chunk in plan_value["groups"]])

    def test_authors_never_reach_the_plan(self):
        summary, _ = self.plan()
        text = Path(summary["plan"]).read_text()
        for name in ("example-reviewer", "Example Author", "author@example.invalid"):
            self.assertNotIn(name, text)

    def test_gh_failure_refuses_and_no_prs_reads_none(self):
        (self.state / "fail.txt").write_text("no git remotes found\n")
        with self.assertRaisesRegex(repo_py.RepoError, "--no-prs"):
            self.plan()
        (self.state / "calls.log").unlink()
        summary, plan_value = self.plan(no_prs=True)
        self.assertFalse((self.state / "calls.log").exists())
        self.assertEqual(summary["prs"], {"status": "skipped", "read": 0})
        self.assertIn(f"commit:{self.oids['branch12'][:12]}", [chunk["key"] for chunk in plan_value["groups"]])

    def test_a_commit_naming_a_pr_the_list_lacks_stops_the_plan(self):
        # Re-review 4: gh's search index can lag a fresh merge.
        self.commit({"other/tool.py": "x = 3\n"}, "Other: tool (#31)", DAY.format("14:00"))
        self.assertFalse(self.plan()[0]["nothing_new"])  # #31 changed nothing in the boundary
        self.oids["squash30"] = self.commit({"app/queue.py": "def play(): return 3\n"},
                                            "Speech: tidy the queue (#30)", DAY.format("14:30"))
        with self.assertRaisesRegex(repo_py.RepoError, "names PR #30, which gh's list lacks"):
            self.plan()
        (self.state / "map.json").write_text(json.dumps(self.oids))
        self.add_pr(30, "squash30", "2026-11-21T14:30:00Z")
        _, plan_value = self.plan()
        self.assertIn("pr:30", [chunk["key"] for chunk in plan_value["groups"]])

    def test_a_list_at_gh_limit_is_refused(self):
        listed = [{"mergeCommit": {"oid": "{{merge12}}"}, "mergedAt": "2026-11-21T12:00:00Z",
                   "number": n} for n in range(repo_py.PR_LIMIT)]
        (self.state / "pr-list.json").write_text(json.dumps(listed))
        with self.assertRaisesRegex(repo_py.RepoError, "may be missing"):
            self.plan()

    def test_a_commit_names_only_paths_the_plan_may_name(self):
        # Review 7: the store commit touched a binary, a secret-like name, a symlink and the repo's store.
        _, plan_value = self.plan()
        commits = {c["subject"]: c for chunk in plan_value["groups"] for c in chunk["commits"]}
        self.assertEqual((commits["Assets: logo and store"]["paths"], commits["Assets: logo and store"]["other"]),
                         ([], 3))
        self.assertEqual((commits["Mac: a stray fix"]["paths"], commits["Mac: a stray fix"]["other"]),
                         (["app/x.py"], 0))


class WatermarkTests(RepoTest):
    def test_a_rerun_of_the_same_range_finds_nothing_new(self):
        self.run_once()
        summary, plan_value = self.plan()
        self.assertTrue(summary["nothing_new"])
        self.assertEqual((plan_value["groups"], plan_value["review"], plan_value["stores"]), ([], [], []))
        self.assertEqual(plan_value["start"], plan_value["revision"])
        with self.assertRaisesRegex(repo_py.RepoError, "nothing new"):
            self.record(summary["plan"], self.base / "unused.json")

    def test_a_later_run_takes_only_what_is_newer(self):
        self.run_once()
        later = self.commit({"app/queue.py": "def play(): return 2\n"}, "Speech: later\n\nItem: spec:next",
                            DAY.format("15:00"))
        summary, plan_value = self.plan()
        self.assertEqual([chunk["key"] for chunk in plan_value["groups"]], ["item:spec:next"])
        self.assertEqual(plan_value["groups"][0]["commits"][0]["oid"], later)
        self.assertEqual((plan_value["review"], plan_value["removed"]), (["app/queue.py"], []))
        self.assertIn("app/x.py", plan_value["unchanged"])

    def test_an_unreviewed_file_is_offered_again(self):
        # Review 5.
        summary, plan_value = self.plan()
        result = self.publish(plan_value)
        with self.assertRaisesRegex(repo_py.RepoError, "only files the plan listed"):
            self.record(summary["plan"], result, unreviewed=["app/missing.py"])
        self.record(summary["plan"], result, unreviewed=["app/cache.py"])
        self.assertNotIn("app/cache.py", json.loads(self.ledger.read_text())["scopes"]["app"]["files"])
        _, again = self.plan()
        self.assertEqual(again["review"], ["app/cache.py"])

    def test_a_scope_stays_with_its_store(self):
        # Review 6.
        self.run_once()
        other = self.base / "other-store"
        for folder in ("entities", "activity", "inbox", "archive"):
            (other / folder).mkdir(parents=True)
        with self.assertRaisesRegex(repo_py.RepoError, "another store"):
            self.plan(store=str(other))

    def test_a_removed_file_is_listed_and_routes_to_entities(self):
        self.run_once()
        self.git("rm", "-q", "app/readme.md")
        self.git("commit", "-q", "-m", "Docs: drop the readme", date=DAY.format("15:00"))
        _, plan_value = self.plan()
        self.assertEqual((plan_value["removed"], plan_value["review"]), (["app/readme.md"], []))
        self.assertEqual(plan_value["stores"], ["entities", "activity"])

    def test_the_watermark_guards_its_scope(self):
        self.run_once()
        with self.assertRaisesRegex(repo_py.RepoError, "first run only"):
            self.plan(start=self.oids["base"])
        with self.assertRaisesRegex(repo_py.RepoError, "boundary changed"):
            self.plan(start=None, path=["app"])
        with self.assertRaisesRegex(repo_py.RepoError, "doesn't descend"):
            self.plan(start=None, revision=self.oids["topic1"])
        self.assertTrue(self.plan(start=None)[0]["nothing_new"])


class LedgerTests(RepoTest):
    def test_scopes_are_distinct_in_one_ledger_and_no_token_is_kept(self):
        _, first = self.run_once()
        self.run_once(scope="queue", path=["app/queue.py"], start=self.oids["base"])
        value = json.loads(self.ledger.read_text())
        self.assertEqual(sorted(value["scopes"]), ["app", "queue"])
        self.assertEqual(value["scopes"]["queue"]["boundary"], ["app/queue.py"])
        self.assertEqual(value["scopes"]["app"]["files"], first["files"])
        publication = Path(value["scopes"]["app"]["publication"])
        self.assertNotIn(repo_py.digest(publication.read_bytes()), self.ledger.read_text())

    def test_no_ledger_needs_new_ledger_and_an_existing_one_refuses_it(self):
        with self.assertRaisesRegex(repo_py.RepoError, "--new-ledger"):
            self.plan(new_ledger=False)
        self.run_once()
        with self.assertRaisesRegex(repo_py.RepoError, "ledger exists"):
            self.plan(new_ledger=True, start=None)

    def test_a_malformed_or_foreign_ledger_stops(self):
        for text, message in (("{", "isn't JSON"), ('{"a": 1}', "shape"),
                              (json.dumps({"contract": repo_py.CONTRACT, "repository": "other", "scopes": {}}),
                               "another repository")):
            self.ledger.write_text(text)
            with self.subTest(text=text), self.assertRaisesRegex(repo_py.RepoError, message):
                self.plan(new_ledger=False)

    def test_only_this_plans_successful_publish_is_recorded(self):
        summary, plan_value = self.plan()
        published = self.publish(plan_value)
        good = json.loads(published.read_text())
        bad = self.base / "bad.json"
        for result, message in (({**good, "action": "validate"}, "successful publish"),
                                ({**good, "stores": ["entities"]}, "successful publish"),
                                ({**good, "placed": ["entities"]}, "successful publish"),
                                ({**good, "snapshot": "0" * 64}, "changed since")):
            bad.write_text(json.dumps(result))
            with self.subTest(result=message), self.assertRaisesRegex(repo_py.RepoError, message):
                self.record(summary["plan"], bad)
        self.assertFalse(self.ledger.exists())
        process = subprocess.run([sys.executable, str(HELPER), "record", "--plan", summary["plan"],
                                  "--publish-result", str(bad)], capture_output=True, text=True)
        self.assertEqual(process.returncode, 1)
        self.assertEqual(json.loads(process.stderr)["action"], "record")
        self.assertFalse(self.ledger.exists())
        self.record(summary["plan"], published)
        self.assertTrue(self.ledger.exists())

    def test_a_handoff_of_another_revision_is_never_recorded(self):
        # Review 8: a handoff from a plan at topic2 (named for it, or under this plan's name), recorded
        # against a plan at HEAD.
        _, older = self.plan(revision=self.oids["topic2"], path=["app"])
        summary, plan_value = self.plan()
        older_result = self.publish(older)
        with self.assertRaisesRegex(repo_py.RepoError, "is named repo-example-app-"):
            self.record(summary["plan"], older_result)
        renamed = self.publish(plan_value, revision=self.oids["topic2"])
        with self.assertRaisesRegex(repo_py.RepoError, "doesn't name this plan's revision"):
            self.record(summary["plan"], renamed)
        self.assertFalse(self.ledger.exists())

    def test_another_scopes_handoff_at_the_same_revision_is_never_recorded(self):
        # Re-review 5.
        summary, plan_value = self.plan()
        _, other = self.plan(scope="queue", path=["app/queue.py"])
        with self.assertRaisesRegex(repo_py.RepoError, "is named repo-example-app-"):
            self.record(summary["plan"], self.publish(other))
        self.assertFalse(self.ledger.exists())

    def test_a_first_record_makes_the_ledgers_folder(self):
        # Review 3: the default folder doesn't exist on a new Mac.
        self.ledger = self.base / "state" / "ops-ingest-repo" / "example.json"
        self.run_once()
        self.assertTrue(self.ledger.is_file())
        self.assertEqual(self.ledger.parent.stat().st_mode & 0o777, 0o700)
        with self.assertRaisesRegex(repo_py.RepoError, "folder must exist"):
            self.plan(ledger=str(self.base / "elsewhere" / "example.json"), new_ledger=False)

    def test_names_follow_the_handoff_name_rule(self):
        # Review 4: the handoff's name is built from both, and publish takes only lowercase-hyphenated.
        for repository, scope in (("my_tool", "app"), ("user.github.io", "app"), ("example", "a--b"),
                                  ("example", "-app"), ("Example", "app")):
            with self.subTest(repository=repository, scope=scope), self.assertRaisesRegex(
                    repo_py.RepoError, "lowercase"):
                self.plan(repository=repository, scope=scope)

    def test_a_ledger_changed_after_the_plan_is_kept_and_refused(self):
        self.run_once()
        self.commit({"app/x.py": "a = 5\n"}, "Mac: later", DAY.format("15:00"))
        summary, plan_value = self.plan(start=None)
        result = self.publish(plan_value)
        edited = self.ledger.read_text().replace('"app"', '"app"', 1) + "\n"
        self.ledger.write_text(edited)
        with self.assertRaisesRegex(repo_py.RepoError, "changed since the plan"):
            self.record(summary["plan"], result)
        self.assertEqual(self.ledger.read_text(), edited)

    def test_a_first_record_never_replaces_a_ledger_made_meanwhile(self):
        summary, plan_value = self.plan()
        result = self.publish(plan_value)
        self.ledger.write_text(json.dumps({"contract": repo_py.CONTRACT, "repository": "example", "scopes": {}}))
        with self.assertRaisesRegex(repo_py.RepoError, "changed since the plan"):
            self.record(summary["plan"], result)

    def test_the_cli_plans_and_prints_json(self):
        out = self.base / "cli-plan.json"
        process = subprocess.run(
            [sys.executable, "-I", str(HELPER), "plan", "--repo", str(self.repo), "--repository", "example",
             "--scope", "app", "--path", "app", "--path", "docs", "--store", str(self.store), "--ledger",
             str(self.ledger), "--new-ledger", "--from", self.oids["base"], "--gh", str(self.gh),
             "--out", str(out)], capture_output=True, text=True, env={**os.environ, "FAKE_GH": str(self.state)})
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(json.loads(process.stdout)["plan"], str(out))
        process = subprocess.run(
            [sys.executable, "-I", str(HELPER), "plan", "--repo", str(self.repo), "--repository", "Bad Name",
             "--scope", "app", "--path", "app", "--store", str(self.store), "--ledger", str(self.ledger),
             "--new-ledger", "--no-prs", "--out", str(self.base / "x.json")], capture_output=True, text=True)
        self.assertEqual(process.returncode, 1)
        self.assertIn("lowercase", json.loads(process.stderr)["error"])


if __name__ == "__main__":
    unittest.main()
