"""The status page's pure parts (status.py), on saved output in fixtures/. From the repo root:
/usr/bin/python3 -I -m unittest discover -s mac/visual
"""
import json
import os
import unittest

import status

FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")


def fixture(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as f:
        return f.read()


AGENTS = fixture("agents.json")
ZMX = fixture("zmx-list.txt")
PS = fixture("ps.txt")
QUEUE = fixture("QUEUE.md")
PLANNER, WATERING, BEDS = ("11111111-0000-4000-8000-000000000001", "22222222-0000-4000-8000-000000000002",
                           "33333333-0000-4000-8000-000000000003")
SIGHTINGS, SOIL, FEEDER = ("44444444-0000-4000-8000-000000000004", "55555555-0000-4000-8000-000000000005",
                           "66666666-0000-4000-8000-000000000006")


def fixture_tabs():
    zmx, parents = status.parse_zmx_list(ZMX), status.parse_ps(PS)
    return {a["sessionId"]: status.tab_of(a["pid"], zmx, parents) for a in status.parse_agents(AGENTS)}


class ParseAgents(unittest.TestCase):
    def test_the_saved_output(self):
        agents = status.parse_agents(AGENTS)
        self.assertEqual(len(agents), 6)
        self.assertEqual({a["kind"] for a in agents}, {"interactive", "background"})

    def test_not_a_json_array(self):
        for text in ("", None, "{half", '{"pid": 1}', "claude: command not found"):
            self.assertIsNone(status.parse_agents(text), text)

    def test_empty_and_odd_entries(self):
        self.assertEqual(status.parse_agents("[]"), [])
        self.assertEqual(status.parse_agents('[1, {"pid": 2}, "x"]'), [{"pid": 2}])


class ParseZmxList(unittest.TestCase):
    def test_each_line_and_the_clients_own(self):
        self.assertEqual(status.parse_zmx_list(ZMX), {900201: "supa-fx-a1", 900202: "supa-fx-a2",
                                                      900203: "supa-fx-a3", 900204: "supa-fx-b1"})

    def test_nothing(self):
        self.assertEqual(status.parse_zmx_list(""), {})
        self.assertEqual(status.parse_zmx_list("no sessions\n"), {})


class ParsePs(unittest.TestCase):
    def test_pids_and_parents(self):
        parents = status.parse_ps(PS)
        self.assertEqual(parents[900001], 900101)
        self.assertEqual(parents[900101], 900201)
        self.assertEqual(parents[1], 0)

    def test_odd_lines(self):
        self.assertEqual(status.parse_ps("  PID  PPID\n 12 1\nx y\n3\n"), {12: 1})


class TabOf(unittest.TestCase):
    def test_two_levels_below_the_zmx_pid(self):
        self.assertEqual(fixture_tabs(), {PLANNER: "supa-fx-a1", WATERING: "supa-fx-a2", BEDS: "supa-fx-a3",
                                          SIGHTINGS: "supa-fx-b1", SOIL: None, FEEDER: None})

    def test_its_own_pid(self):
        self.assertEqual(status.tab_of(5, {5: "supa-x"}, {}), "supa-x")

    def test_no_zmx_ancestor(self):
        self.assertIsNone(status.tab_of(900005, status.parse_zmx_list(ZMX), status.parse_ps(PS)))
        self.assertIsNone(status.tab_of(42, {}, {}))
        self.assertIsNone(status.tab_of(None, {1: "supa-x"}, {}))

    def test_the_walks_limit(self):
        parents = {n: n + 1 for n in range(100, 200)}   # 100's parent is 101, and so on
        self.assertEqual(status.tab_of(100, {130: "supa-30"}, parents), "supa-30")
        self.assertIsNone(status.tab_of(100, {131: "supa-31"}, parents))

    def test_a_loop_ends(self):
        self.assertIsNone(status.tab_of(7, {}, {7: 8, 8: 7}))


class RepoOf(unittest.TestCase):
    def test_a_worktree_belongs_to_its_repo(self):
        self.assertEqual(status.repo_of("/Users/alex/dev/garden-app/.claude/worktrees/beds"),
                         ("/Users/alex/dev/garden-app", "beds"))
        self.assertEqual(status.repo_of("/Users/alex/dev/garden-app/.claude/worktrees/beds/src"),
                         ("/Users/alex/dev/garden-app", "beds"))

    def test_any_other_folder_is_its_own_repo(self):
        self.assertEqual(status.repo_of("/Users/alex/dev/garden-app"), ("/Users/alex/dev/garden-app", None))
        self.assertEqual(status.repo_of("/Users/alex/dev/garden-app/src"), ("/Users/alex/dev/garden-app/src", None))


class BuildStatus(unittest.TestCase):
    def build(self, **changes):
        args = dict(agents=status.parse_agents(AGENTS), tabs=fixture_tabs(), front="supa-fx-a2",
                    waiting={"supa-fx-a3"}, voice_on=True, queue=None)
        args.update(changes)
        return status.build_status(**args)

    def test_groups_by_repo_case_insensitively_oldest_first(self):
        got = self.build()
        self.assertEqual([(g["repo"], g["path"]) for g in got["groups"]],
                         [("Bird-log", "/Users/alex/dev/Bird-log"), ("garden-app", "/Users/alex/dev/garden-app")])
        self.assertEqual([[s["name"] for s in g["sessions"]] for g in got["groups"]],
                         [["Sightings", "feeder"], ["soil-check", "Planner", "Watering", "Raised beds"]])

    def test_the_top_level(self):
        got = self.build()
        self.assertEqual((got["voice_on"], got["front"], got["agents_ok"], got["queue"]), (True, "supa-fx-a2", True, None))
        self.assertFalse(self.build(voice_on=False, front=None)["voice_on"])

    def test_a_session_row(self):
        rows = {s["sessionId"]: s for g in self.build()["groups"] for s in g["sessions"]}
        self.assertEqual(rows[BEDS], {
            "sessionId": BEDS, "name": "Raised beds", "kind": "interactive", "status": "busy",
            "waitingFor": None, "startedAt": 1794700300000, "worktree": "beds", "tab": "supa-fx-a3",
            "front": False, "summary_waiting": True, "done": False})
        self.assertTrue(rows[WATERING]["front"])
        self.assertFalse(rows[WATERING]["summary_waiting"])
        self.assertEqual((rows[FEEDER]["status"], rows[FEEDER]["waitingFor"], rows[FEEDER]["tab"], rows[FEEDER]["done"]),
                         ("waiting", "permission prompt", None, False))
        self.assertTrue(rows[SOIL]["done"])
        self.assertEqual(rows[SOIL]["worktree"], "soil")

    def test_an_entry_with_no_name_is_its_repos(self):
        agents = json.loads(AGENTS)
        for a in agents:
            if a["sessionId"] == PLANNER:
                del a["name"]
        rows = {s["sessionId"]: s for g in self.build(agents=agents)["groups"] for s in g["sessions"]}
        self.assertEqual(rows[PLANNER]["name"], "garden-app")

    def test_no_tab_is_never_front_or_waiting(self):
        got = self.build(tabs={}, front=None, waiting={None})
        rows = [s for g in got["groups"] for s in g["sessions"]]
        self.assertFalse(any(s["front"] or s["summary_waiting"] or s["tab"] for s in rows))

    def test_agents_that_failed(self):
        got = self.build(agents=None)
        self.assertEqual((got["agents_ok"], got["groups"]), (False, []))

    def test_no_sessions(self):
        got = self.build(agents=[])
        self.assertEqual((got["agents_ok"], got["groups"]), (True, []))

    def test_the_queue_goes_in(self):
        queue = status.parse_queue(QUEUE)
        self.assertEqual(self.build(queue=queue)["queue"], queue)


REPOS, WORKTREES = fixture("supacode-repos.txt"), fixture("supacode-worktrees.txt")
WORKTREE_FILES = ("garden-app", "empty-repo", "bird-log", "beds", "loose")   # worktree list's order
AT = 1794700700


def fixture_layout():
    worktrees = status.parse_ids(WORKTREES)
    tabs = {w: status.parse_ids(fixture("supacode-tabs-%s.txt" % name)) for w, name in zip(worktrees, WORKTREE_FILES)}
    return status.parse_ids(REPOS), worktrees, tabs


def fixture_sessions(agents=None):
    return status.tab_sessions(status.parse_agents(AGENTS) if agents is None else agents,
                               status.parse_zmx_list(ZMX), status.parse_ps(PS))


class SupacodeLists(unittest.TestCase):
    def test_ids_one_a_line(self):
        self.assertEqual(status.parse_ids("A\n\n  B \nC"), ["A", "B", "C"])
        self.assertEqual(status.parse_ids(""), [])
        self.assertEqual(status.parse_ids(None), [])

    def test_an_id_is_its_path_percent_encoded(self):
        self.assertEqual(status.id_path(status.parse_ids(WORKTREES)[3]), "/Users/alex/dev/garden-app/.claude/worktrees/beds/")
        self.assertEqual(status.id_path("%2FUsers%2Fa%20b%2F"), "/Users/a b/")

    def test_a_tabs_zmx_session(self):
        self.assertEqual(status.tab_session("FX-A2\n"), "supa-fx-a2")
        self.assertIsNone(status.tab_session(""))


class TabSessions(unittest.TestCase):
    def test_each_tabs_interactive_session(self):
        got = fixture_sessions()
        self.assertEqual({tab: entry["sessionId"] for tab, entry in got.items()},
                         {"supa-fx-a1": PLANNER, "supa-fx-a2": WATERING, "supa-fx-a3": BEDS, "supa-fx-b1": SIGHTINGS})

    def test_the_fewest_steps_from_the_zmx_pid_win_then_the_first(self):
        zmx, parents = {10: "supa-t"}, {11: 10, 12: 11, 13: 12}
        agents = [{"kind": "interactive", "pid": 13, "sessionId": "deep"},
                  {"kind": "interactive", "pid": 11, "sessionId": "near"},
                  {"kind": "interactive", "pid": 12, "sessionId": "mid"},
                  {"kind": "interactive", "pid": 11, "sessionId": "near-too"},
                  {"kind": "background", "pid": 10, "sessionId": "worker"}]
        self.assertEqual(status.tab_sessions(agents, zmx, parents)["supa-t"]["sessionId"], "near")

    def test_no_agents(self):
        self.assertEqual(status.tab_sessions(None, {}, {}), {})


class ActivityCounts(unittest.TestCase):
    def test_a_fresh_file(self):
        data = json.loads(fixture("tab-activity.json"))
        self.assertEqual(status.activity_counts(data, AT + 5), {"supa-fx-a1": 2, "supa-fx-a2": 0, "supa-fx-b1": 1})
        self.assertEqual(status.activity_counts(data, AT + 10), {"supa-fx-a1": 2, "supa-fx-a2": 0, "supa-fx-b1": 1})

    def test_one_11_s_old_is_no_count(self):
        self.assertEqual(status.activity_counts(json.loads(fixture("tab-activity-old.json")), AT), {})
        self.assertEqual(status.activity_counts(json.loads(fixture("tab-activity.json")), AT + 11), {})

    def test_not_one(self):
        for data in (None, [], {"tabs": {}}, {"at": "1794700700", "tabs": {}}, {"at": True, "tabs": {}}):
            self.assertEqual(status.activity_counts(data, AT), {}, data)
        odd = {"at": AT, "tabs": {"a": {"background": -1}, "b": {"background": 1.5}, "c": {"background": True},
                                  "d": 3, "e": {}, "f": {"background": 4}}}
        self.assertEqual(status.activity_counts(odd, AT), {"f": 4})


class ParseRecentTabs(unittest.TestCase):
    def test_the_listeners_file(self):
        self.assertEqual(status.parse_recent_tabs('["FX-B1","FX-A1",""]\n'), ["FX-B1", "FX-A1"])

    def test_missing_or_not_a_list_of_strings_is_none(self):
        for text in (None, "", "[half", "{}", '"FX-A1"', '["FX-A1", 2]', "null"):
            self.assertEqual(status.parse_recent_tabs(text), [], text)


class BuildSidebar(unittest.TestCase):
    def build(self, sessions=None, activity=None, now=AT, recent=None):
        return status.build_sidebar(*fixture_layout(), fixture_sessions() if sessions is None else sessions,
                                    json.loads(fixture("tab-activity.json")) if activity is None else activity, now,
                                    recent=recent)

    def test_no_recent_tabs_supacodes_order(self):
        # worktree list's order, as the D-pad's walkOrder: garden-app, then Bird-log, then beds (FX-A3,
        # garden-app's .claude/worktrees/ worktree, so in garden-app's repo)
        got = self.build()
        self.assertEqual([(t["repo"], t["tab"]) for t in got],
                         [("garden-app", "FX-A2"), ("garden-app", "FX-A1"), ("Bird-log", "FX-B1"), ("garden-app", "FX-A3")])

    def test_the_d_pads_order_then_the_rest_in_supacodes(self):
        got = self.build(recent=["FX-B1", "FX-A3"])
        self.assertEqual([t["tab"] for t in got], ["FX-B1", "FX-A3", "FX-A2", "FX-A1"])
        got = self.build(recent=["FX-A1", "FX-B1", "FX-A2", "FX-A3"])
        self.assertEqual([t["tab"] for t in got], ["FX-A1", "FX-B1", "FX-A2", "FX-A3"])

    def test_unknown_ids_shell_tabs_and_repeats_in_recent_are_skipped(self):
        got = self.build(recent=["GONE-1", "SHELL-1", "FX-A3", "GONE-2", "FX-A3", "FX-B1"])
        self.assertEqual([t["tab"] for t in got], ["FX-A3", "FX-B1", "FX-A2", "FX-A1"])
        got = self.build(recent=["FX-A3", "FX-B1", "FX-A3"])   # the first copy wins
        self.assertEqual([t["tab"] for t in got], ["FX-A3", "FX-B1", "FX-A2", "FX-A1"])

    def test_recent_ids_match_by_their_session(self):
        got = self.build(recent=["fx-a3", " FX-B1 "])
        self.assertEqual([t["tab"] for t in got], ["FX-A3", "FX-B1", "FX-A2", "FX-A1"])

    def test_each_row(self):
        rows = {t["tab"]: t for t in self.build()}
        self.assertEqual(rows["FX-A3"], {"tab": "FX-A3", "session": "supa-fx-a3", "repo": "garden-app",
                                         "name": "Raised beds", "status": "busy", "waitingFor": None,
                                         "summary_waiting": False})
        self.assertEqual(rows["FX-A1"], {"tab": "FX-A1", "session": "supa-fx-a1", "repo": "garden-app",
                                         "name": "Planner", "status": "idle", "waitingFor": None,
                                         "summary_waiting": False, "background": 2})
        self.assertEqual(rows["FX-B1"]["repo"], "Bird-log")
        self.assertEqual((rows["FX-A2"]["background"], rows["FX-B1"]["background"]), (0, 1))

    def test_a_rows_summary_waiting_from_the_waiting_set(self):
        # AO-11: the sidebar's dot, from the zmx sessions with a run/waiting/<session>/*.txt
        got = status.build_sidebar(*fixture_layout(), fixture_sessions(), None, AT,
                                   waiting={"supa-fx-a1", "supa-fx-a2", "supa-gone"})
        self.assertEqual({t["tab"]: t["summary_waiting"] for t in got},
                         {"FX-A2": True, "FX-A1": True, "FX-B1": False, "FX-A3": False})
        self.assertFalse(any(t["summary_waiting"] for t in status.build_sidebar(
            *fixture_layout(), fixture_sessions(), None, AT, waiting=set())))

    def test_a_waiting_tab_and_a_tab_with_no_name(self):
        agents = json.loads(AGENTS)
        for a in agents:
            if a["sessionId"] == SIGHTINGS:
                a.update(status="waiting", waitingFor="permission prompt")
            if a["sessionId"] == PLANNER:
                del a["name"]
        rows = {t["tab"]: t for t in self.build(sessions=fixture_sessions(agents))}
        self.assertEqual((rows["FX-B1"]["status"], rows["FX-B1"]["waitingFor"]), ("waiting", "permission prompt"))
        self.assertEqual(rows["FX-A1"]["name"], "garden-app")

    def test_shell_tabs_workers_and_empty_repos_get_no_row(self):
        got = self.build()
        tabs = [t["tab"] for t in got]
        self.assertNotIn("SHELL-1", tabs)
        self.assertNotIn("SHELL-2", tabs)
        self.assertNotIn("empty-repo", [t["repo"] for t in got])
        self.assertNotIn("loose", [t["repo"] for t in got])
        sessions = {t["session"] for t in got}
        self.assertEqual(len(sessions), 4)   # soil-check and feeder, the workers, have no tab

    def test_a_worktree_under_no_repo_is_its_own_repo(self):
        repos, worktrees, tabs = fixture_layout()
        sessions = dict(fixture_sessions(), **{"supa-shell-2": {"name": "Loose one", "status": "idle"}})
        got = status.build_sidebar(repos, worktrees, tabs, sessions, None, AT)
        self.assertEqual([t["repo"] for t in got], ["garden-app", "garden-app", "Bird-log", "garden-app", "loose"])

    def test_the_longest_repo_prefix_wins(self):
        repos = ["%2Fa%2Fapp%2F", "%2Fa%2Fapp%2F.claude%2Fworktrees%2Fx%2F", "%2Fa%2Fapp-two%2F"]
        worktrees = ["%2Fa%2Fapp-two%2F", "%2Fa%2Fapp%2F.claude%2Fworktrees%2Fx%2F"]
        tabs = {worktrees[0]: ["T2"], worktrees[1]: ["T1"]}
        sessions = {"supa-t1": {"name": "One"}, "supa-t2": {"name": "Two"}}
        got = status.build_sidebar(repos, worktrees, tabs, sessions, None, AT)
        self.assertEqual([(t["repo"], t["name"]) for t in got], [("app-two", "Two"), ("x", "One")])

    def test_a_stale_activity_file_no_counts(self):
        rows = self.build(now=AT + 11)
        self.assertFalse(any("background" in t for t in rows))
        rows = self.build(activity=json.loads(fixture("tab-activity-old.json")))
        self.assertFalse(any("background" in t for t in rows))

    def test_its_inputs_answered(self):
        agents, zmx, parents = status.parse_agents(AGENTS), status.parse_zmx_list(ZMX), status.parse_ps(PS)
        repos, worktrees, _ = fixture_layout()
        self.assertTrue(status.sidebar_inputs_ok(agents, zmx, parents, repos, worktrees))
        self.assertTrue(status.sidebar_inputs_ok([], zmx, parents, repos, worktrees))   # no sessions is an answer
        for failed in ((None, zmx, parents, repos, worktrees), (agents, {}, parents, repos, worktrees),
                       (agents, zmx, {}, repos, worktrees), (agents, zmx, parents, [], worktrees),
                       (agents, zmx, parents, repos, [])):
            self.assertFalse(status.sidebar_inputs_ok(*failed))

    def test_supacode_not_answering_no_rows(self):
        self.assertEqual(status.build_sidebar([], [], {}, fixture_sessions(), None, AT), [])


TRANSCRIPT = fixture("transcript-context.jsonl")


class ClaudeContext(unittest.TestCase):
    def test_the_last_main_agent_record_skipping_sidechain_synthetic_and_a_half_line(self):
        # The record with no output_tokens, 4 + 130000: the sidechain's, <synthetic>'s, the one with no
        # usage and the half-written last line come after it and count for nothing.
        self.assertEqual(status.claude_context(TRANSCRIPT), 130004)

    def test_each_rule(self):
        def record(**changes):
            r = {"type": "assistant", "isSidechain": False,
                 "message": {"model": "m", "usage": {"input_tokens": 1, "cache_creation_input_tokens": 2,
                                                     "cache_read_input_tokens": 3, "output_tokens": 4}}}
            r.update(changes)
            return r
        self.assertEqual(status.claude_usage(record()), 10)
        self.assertEqual(status.claude_usage(record(isSidechain=None)), 10)
        self.assertIsNone(status.claude_usage(record(isSidechain=True)))
        self.assertIsNone(status.claude_usage(record(type="user")))
        self.assertIsNone(status.claude_usage(record(message={"model": "<synthetic>", "usage": {"input_tokens": 1}})))
        self.assertIsNone(status.claude_usage(record(message={"model": "m"})))
        self.assertEqual(status.claude_usage(record(message={"usage": {}})), 0)
        self.assertEqual(status.claude_usage(record(message={"usage": {"input_tokens": "9", "output_tokens": True,
                                                                       "cache_read_input_tokens": 5}})), 5)

    def test_a_line_separator_inside_a_string_doesnt_split_its_line(self):
        first = '{"type":"assistant","message":{"usage":{"input_tokens":3}}}'
        last = '{"type":"assistant","message":{"content":"a b c\u0085d","usage":{"input_tokens":7}}}'
        self.assertEqual(status.claude_context(first + "\n" + last + "\n"), 7)

    def test_only_lines_with_the_mark_are_parsed(self):
        spaced = '{"type": "assistant", "message": {"usage": {"input_tokens": 7}}}'
        self.assertIsNone(status.claude_context(spaced))
        self.assertIsNone(status.claude_context(""))
        self.assertIsNone(status.claude_context(None))

    def test_the_project_folder(self):
        self.assertEqual(status.project_folder("/Users/alex/dev/garden-app/.claude/worktrees/beds"),
                         "-Users-alex-dev-garden-app--claude-worktrees-beds")
        self.assertEqual(status.project_folder("/a b/ü_1"), "-a-b---1")

    def test_the_marks(self):
        self.assertEqual(status.context_marks("250000 450000"), [250000, 450000])
        self.assertEqual(status.context_marks("450000 100000"), [100000, 450000])
        for text in (None, "", "x", "0"):
            self.assertEqual(status.context_marks(text), [250000, 450000], text)

    def test_a_rows_context(self):
        got = status.build_sidebar(*fixture_layout(), fixture_sessions(), None, AT, {"supa-fx-a1": 130004, "supa-fx-b1": None})
        rows = {t["tab"]: t for t in got}
        self.assertEqual(rows["FX-A1"]["context"], 130004)
        self.assertNotIn("context", rows["FX-B1"])
        self.assertNotIn("context", rows["FX-A2"])


MARKER = "PRIVATE-MARKER-4c1e"


def usage_record(kind, inp, out, window=272000, text=MARKER):
    return json.dumps({"type": "session.usage_record", "id": "u", "data": {"usage": {
        "interactionType": kind, "inputTokens": inp, "outputTokens": out, "maxPromptTokens": window,
        "model": "m", "note": text}}}, separators=(",", ":"))


class CopilotSessions(unittest.TestCase):
    def test_lock_names(self):
        self.assertEqual(status.copilot_lock_pid("inuse.4242.lock"), 4242)
        for name in ("inuse..lock", "inuse.x.lock", "events.jsonl", "inuse.42", "workspace.yaml"):
            self.assertIsNone(status.copilot_lock_pid(name), name)

    def test_workspace_lines(self):
        text = 'id: abc\ncwd: /Users/alex/dev/garden-app\nname: "Plan the \\"beds\\""\nsummary: ' + MARKER + '\n'
        self.assertEqual(status.yaml_value(text, "name"), 'Plan the "beds"')
        self.assertEqual(status.yaml_value(text, "cwd"), "/Users/alex/dev/garden-app")
        self.assertEqual(status.yaml_value("name: 'It''s mine'\n", "name"), "It's mine")
        self.assertIsNone(status.yaml_value("name:\n", "name"))
        self.assertIsNone(status.yaml_value("  name: nested\n", "name"))
        self.assertIsNone(status.yaml_value(None, "name"))

    def test_status_files(self):
        self.assertEqual(status.parse_copilot_status('{"pid": 7, "sessionId": "s", "cwd": "/a", "status": "busy"}'),
                         (7, {"sessionId": "s", "cwd": "/a", "status": "busy"}))
        for text in ("", "{", "[]", '{"pid": "7", "sessionId": "s", "cwd": "/a"}', '{"pid": 7, "cwd": "/a"}',
                     '{"pid": 7, "sessionId": "s", "cwd": ""}', '{"pid": true, "sessionId": "s", "cwd": "/a"}'):
            self.assertIsNone(status.parse_copilot_status(text), text)

    def test_the_listeners_order_and_live_processes_only(self):
        locks = [(11, "with-status"), (12, "no-status"), (13, "dead")]
        statuses = [(11, {"sessionId": "old-id", "cwd": "/a", "status": "busy"}),
                    (14, {"sessionId": "unlocked", "cwd": "/b", "status": "idle"}),
                    (15, {"sessionId": "stale", "cwd": "/c", "status": "idle"})]
        workspaces = {"with-status": ("With", "/w"), "no-status": ("No", None)}
        got = status.copilot_entries(locks, statuses, workspaces, {11: 1, 12: 1, 14: 1})
        self.assertEqual([(e["pid"], e["sessionId"], e["name"], e["cwd"], e["status"]) for e in got], [
            (12, "no-status", "No", "", None), (11, "with-status", "With", "/w", "busy"), (14, "unlocked", None, "/b", "idle")])
        self.assertTrue(all(e["kind"] == "interactive" for e in got))

    def test_one_per_tab_the_nearest_then_the_first(self):
        # zmx pid 100 (supa-t); a shell 101 under it; copilot 102 under the shell, and 103 under 102
        # (a nested copilot); 200 under nothing (the hooks' copilot -p after detach).
        zmx, parents = {100: "supa-t"}, {101: 100, 102: 101, 103: 102, 104: 101, 200: 1}
        entries = status.copilot_entries([(103, "deep"), (102, "near"), (104, "tie"), (200, "no-tab")], [],
                                         {}, parents)
        winners = status.tab_sessions(entries, zmx, parents)
        self.assertEqual({tab: e["sessionId"] for tab, e in winners.items()}, {"supa-t": "near"})

    def test_a_copilot_under_a_claude_code_tab_takes_that_tab(self):
        # The Claude tab's claude is 301 under zmx 300; a copilot it runs is 303 under a python 302.
        zmx, parents = {300: "supa-claude"}, {301: 300, 302: 301, 303: 302}
        entries = status.copilot_entries([(303, "nested")], [], {"nested": ("Nested", "/n")}, parents)
        self.assertEqual(status.tab_sessions(entries, zmx, parents)["supa-claude"]["name"], "Nested")


class CopilotContext(unittest.TestCase):
    def test_the_last_main_agent_record_and_its_window(self):
        text = "\n".join([usage_record("conversation-agent", 1000, 50), usage_record("conversation-agent", 180000, 900),
                          usage_record("conversation-subagent", 5, 5, window=128000),
                          '{"type":"assistant.message","data":{"content":"' + MARKER + '"}}',
                          '{"type":"session.usage_record","data":{"usage":{"interactionType":"conversation-agent","inp'])
        self.assertEqual(status.copilot_context(text), (180900, 272000))

    def test_no_main_record_or_no_window(self):
        self.assertIsNone(status.copilot_context(usage_record("conversation-subagent", 5, 5)))
        self.assertIsNone(status.copilot_context(""))
        no_window = '{"type":"session.usage_record","data":{"usage":{"interactionType":"conversation-agent","inputTokens":9}}}'
        self.assertEqual(status.copilot_context(no_window), (9, None))

    def test_a_rows_context_against_its_window(self):
        got = status.build_sidebar(*fixture_layout(), fixture_sessions(), None, AT,
                                   {"supa-fx-a1": (180900, 272000), "supa-fx-a2": (9, None)})
        rows = {t["tab"]: t for t in got}
        self.assertEqual((rows["FX-A1"]["context"], rows["FX-A1"]["context_window"]), (180900, 272000))
        self.assertEqual(rows["FX-A2"]["context"], 9)
        self.assertNotIn("context_window", rows["FX-A2"])


class NextPage(unittest.TestCase):
    def test_every_page_with_each_step(self):
        expected = {
            "status": {"up": "summary", "down": "reply"},
            "summary": {"up": "spoken", "down": "status"},
            "spoken": {"up": "reply", "down": "summary"},
            "reply": {"up": "status", "down": "spoken"},
        }
        for current in status.PAGES:
            for step in ("up", "down"):
                self.assertEqual(status.next_page(current, step), expected[current][step], (current, step))
            for page in status.PAGES:
                self.assertEqual(status.next_page(current, page), page, (current, page))
            for bad in ("", None, "left", "UP", "up\n", "page"):
                self.assertIsNone(status.next_page(current, bad), (current, bad))

    def test_an_unknown_current_counts_as_summary(self):
        for current in (None, "", "other"):
            self.assertEqual(status.next_page(current, "up"), "spoken")
            self.assertEqual(status.next_page(current, "down"), "status")


class ParseQueue(unittest.TestCase):
    def test_sections_in_the_files_order(self):
        got = status.parse_queue(QUEUE)
        self.assertEqual([(s["name"], [i["id"] for i in s["items"]]) for s in got["sections"]], [
            ("In Progress", ["VA-90"]), ("Blocked", []), ("Todo", ["VA-91", "VA-93"]), ("Backlog", ["AO-1"]),
            ("Done", ["VA-89"]), ("Canceled", ["VA-88"])])

    def test_each_cell_with_the_owner_column(self):
        sections = status.parse_queue(QUEUE)["sections"]
        todo = sections[2]["items"]
        self.assertEqual(todo[0], {
            "id": "VA-91", "title": "Calendar by voice", "repo": "voice-actions", "spec": "calendar",
            "spec_path": "../voice-actions/specs/calendar.md", "blocked_by": ["VA-90"], "owner": "",
            "added": "2026-11-13", "note": "Released by Curtis; waits for VA-90"})
        self.assertEqual((todo[1]["repo"], todo[1]["spec"], todo[1]["spec_path"], todo[1]["blocked_by"], todo[1]["owner"],
                          todo[1]["note"]), ("life-ops", "both", "specs/both.md", ["VA-90", "VA-91"], "", ""))
        in_progress = sections[0]["items"][0]
        self.assertEqual((in_progress["owner"], in_progress["added"], in_progress["note"]),
                         ("coo battery", "2026-11-12", "Worker `battery` on `worktree-battery`, started 18:05"))

    def test_each_cell_without_the_owner_column(self):
        done = status.parse_queue(QUEUE)["sections"][4]["items"][0]
        self.assertEqual(done, {
            "id": "VA-89", "title": "Pair the second controller", "repo": "voice-actions", "spec": "pairing",
            "spec_path": "specs/archive/pairing.md", "blocked_by": [], "owner": "",
            "added": "2026-11-11", "note": "Done and archived"})

    def test_cells_by_header_in_any_order(self):
        text = ("## Todo\n\n| Note | Added | Owner | ID | Blocked by | Title | Spec | Repo |\n"
                "|---|---|---|---|---|---|---|---|\n"
                "| A note | 2026-11-16 | coo voice-actions | AO-95 | VA-90 | Reordered | [s](plans/s.md) | ai-ops |\n")
        self.assertEqual(status.parse_queue(text)["sections"][0]["items"], [{
            "id": "AO-95", "title": "Reordered", "repo": "ai-ops", "spec": "s", "spec_path": "plans/s.md",
            "blocked_by": ["VA-90"], "owner": "coo voice-actions", "added": "2026-11-16", "note": "A note"}])

    def test_the_spec_cell_in_both_forms(self):
        # The old link relative to the home, and the bare path inside the row's repo
        # (specs/agent-names-and-home.md, step 10), read alike until the queue's migration and after.
        text = ("## Todo\n\n| ID | Repo | Spec |\n|---|---|---|\n"
                "| VA-1 | voice-actions | [old](../voice-actions/specs/old.md) |\n"
                "| VA-2 | voice-actions | specs/new.md |\n| VA-3 | voice-actions | specs/archive/done.md |\n"
                "| AO-4 | ai-ops | plans/home-plan.md |\n| AO-5 | ai-ops | not a path |\n| AO-6 | ai-ops | |\n")
        self.assertEqual([(i["spec"], i["spec_path"]) for i in status.parse_queue(text)["sections"][0]["items"]], [
            ("old", "../voice-actions/specs/old.md"), ("new", "specs/new.md"), ("done", "specs/archive/done.md"),
            ("home-plan", "plans/home-plan.md"), ("not a path", ""), ("", "")])

    def test_any_prefix_but_only_an_id(self):
        text = ("## Todo\n\n| ID | Title |\n|---|---|\n| AO-1 | New |\n| PO-12 | Work |\n| VA-7 | Old |\n"
                "| ID | Title |\n| va-8 | lowercase |\n| AO- | no number |\n| AO-1x | trailing |\n")
        self.assertEqual([i["id"] for i in status.parse_queue(text)["sections"][0]["items"]], ["AO-1", "PO-12", "VA-7"])

    def test_an_older_product_column_is_kept_as_it_is(self):
        text = "## Todo\n\n| ID | Title | Product |\n|---|---|---|\n| VA-9 | Old row | mac |\n"
        item = status.parse_queue(text)["sections"][0]["items"][0]
        self.assertEqual((item["repo"], item["product"]), ("", "mac"))

    def test_a_short_row_and_a_missing_column(self):
        text = "## Todo\n\n| ID | Title | Note |\n|---|---|---|\n| VA-96 | Short |\n"
        item = status.parse_queue(text)["sections"][0]["items"][0]
        self.assertEqual((item["id"], item["title"], item["note"], item["owner"], item["added"], item["blocked_by"]),
                         ("VA-96", "Short", "", "", "", []))

    def test_an_empty_spec_and_blocked_by(self):
        backlog = status.parse_queue(QUEUE)["sections"][3]["items"][0]
        self.assertEqual((backlog["repo"], backlog["spec"], backlog["spec_path"], backlog["blocked_by"]),
                         ("", "", "", []))

    def test_a_none_section_and_no_file(self):
        self.assertEqual(status.parse_queue(QUEUE)["sections"][1], {"name": "Blocked", "items": []})
        self.assertIsNone(status.parse_queue(None))
        self.assertEqual(status.parse_queue(""), {"sections": []})

    def test_the_real_queues_ids(self):
        # The order outcome 4 compares: every row with an ID, any prefix, top to bottom.
        ids = [cell for cell in (line.split("|")[1].strip() for line in QUEUE.splitlines() if line.startswith("| "))
               if status.QUEUE_ID.match(cell)]
        got = [i["id"] for s in status.parse_queue(QUEUE)["sections"] for i in s["items"]]
        self.assertEqual(got, ids)
        self.assertEqual(len(got), 6)


class QueuePath(unittest.TestCase):
    def test_the_homes_queue(self):
        self.assertEqual(status.queue_path('{"home": "/Users/x/dev/personal/ai-ops"}\n'),
                         "/Users/x/dev/personal/ai-ops/QUEUE.md")

    def test_no_home(self):
        for text in (None, "", "{half", "[]", '"/a"', "{}", '{"home": ""}', '{"home": 3}'):
            self.assertIsNone(status.queue_path(text), text)


if __name__ == "__main__":
    unittest.main()
