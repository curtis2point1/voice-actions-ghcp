"""Open A's budget: the core at most 1,500 words, each action's load at most 3,000 (wc -w's count)."""

from pathlib import Path
import re
import unittest


SKILL = Path(__file__).absolute().parents[1]
# Each action's load: SKILL.md, core.md and the action's own reference (SKILL.md's table).
LOADS = {
    "read": ["references/read.md"],
    "add": ["references/add.md"],
    "note": ["references/maintain.md"],
    "edit": ["references/maintain.md"],
    "resolve": ["references/maintain.md"],
    "rename": ["references/maintain.md"],
    "init": ["references/init.md"],
    "notes": [],
    "help": [],
}


def words(relative):
    return len((SKILL / relative).read_text().split())


class BudgetTests(unittest.TestCase):
    def test_the_core_is_within_1500_words(self):
        self.assertLessEqual(words("core.md"), 1500)

    def test_each_action_load_is_within_3000_words(self):
        for action, references in LOADS.items():
            with self.subTest(action=action):
                total = sum(words(path) for path in ["SKILL.md", "core.md", *references])
                self.assertLessEqual(total, 3000, f"{action}: {total} words")

    def test_the_table_names_every_action_and_its_reference(self):
        table = (SKILL / "SKILL.md").read_text().split("| Action |", 1)[1].split("\n\n", 1)[0]
        named = {}
        for row in table.splitlines()[2:]:
            action = re.match(r"\| `(\w+)", row)[1]
            named[action] = re.findall(r"\((references/[a-z]+\.md)\)", row)
        self.assertEqual(named, LOADS)

    def test_the_two_store_rules_share_one_body_and_name_only_the_four_folders(self):
        bodies, globs = [], []
        for name in ("ops-docs.md", "fd-docs.instructions.md"):
            text = (SKILL / "assets" / name).read_text()
            header, body = text[4:].split("\n---\n", 1)
            bodies.append(body)
            globs.append(sorted(re.findall(r"docs/[a-z]+/\*\*", header)))
            self.assertNotIn('"docs/**"', header)
        self.assertEqual(bodies[0], bodies[1])
        self.assertEqual(globs[0], globs[1])
        self.assertEqual(globs[0], sorted(f"docs/{name}/**" for name in ("entities", "activity", "inbox", "archive")))


if __name__ == "__main__":
    unittest.main()
