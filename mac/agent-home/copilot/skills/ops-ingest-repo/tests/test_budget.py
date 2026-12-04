"""Open A's budget for this connector's one action: its load (SKILL.md, the core sections it reads, and both
references) at most 3,000 words (wc -w's count)."""

from pathlib import Path
import re
import unittest


SKILL = Path(__file__).absolute().parents[1]
CORE = SKILL.parent / "ops-knowledge" / "core.md"


def words(text):
    return len(text.split())


def core_slice():
    """What SKILL.md's sed range prints of the core: from its first heading line through its last."""
    # The agent's own folder ([a-z]+), as each tree's SKILL.md names it.
    command = re.search(r"sed -n '/\^## ([^/]+)/,/\^## ([^/]+)/p' ~/\.[a-z]+/skills/ops-knowledge/core\.md",
                        (SKILL / "SKILL.md").read_text())
    lines = CORE.read_text().splitlines()
    first = lines.index(f"## {command[1]}")
    last = lines.index(f"## {command[2]}", first)
    return command, lines[first:last + 1]


class BudgetTests(unittest.TestCase):
    def test_the_sed_range_prints_exactly_the_handoff_and_connectors_sections(self):
        command, lines = core_slice()
        self.assertEqual(command.groups(), ("The handoff", "Projections"))
        sections, fenced = [], False
        for line in lines:  # the handoff's example is fenced and has headings of its own
            fenced ^= line.startswith("```")
            if not fenced and line.startswith("## "):
                sections.append(line[3:])
        self.assertEqual(sections, ["The handoff", "Connectors", "Projections"])

    def test_the_load_is_within_3000_words(self):
        _, lines = core_slice()
        total = sum(words((SKILL / path).read_text()) for path in
                    ["SKILL.md", "references/code.md", "references/history.md"]) + words("\n".join(lines))
        self.assertLessEqual(total, 3000, f"{total} words")


if __name__ == "__main__":
    unittest.main()
