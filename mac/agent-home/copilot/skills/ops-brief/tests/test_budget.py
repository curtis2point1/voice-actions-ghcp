"""Open A's budget for this projection's one action: its load (SKILL.md and the core sections its sed
ranges print) at most 3,000 words (wc -w's count)."""

from pathlib import Path
import re
import subprocess
import unittest


SKILL = Path(__file__).absolute().parents[1]
CORE = SKILL.parent / "ops-knowledge" / "core.md"


def words(text):
    return len(text.split())


def core_slice():
    """What SKILL.md's sed command prints of the core, range by range, as sed would."""
    # The agent's own folder ([a-z]+), as each tree's SKILL.md names it.
    command = re.search(r"sed -n '([^']+)' ~/\.[a-z]+/skills/ops-knowledge/core\.md", (SKILL / "SKILL.md").read_text())
    ranges = re.findall(r"/\^## ([^/]+)/,(?:/\^## ([^/]+)/|\$)p", command[1])
    lines, printed = CORE.read_text().splitlines(), []
    for start, end in ranges:
        # sed's addresses match a line's start, so "^## Writing" ends at "## Writing: Capture, ...".
        first = next(n for n, line in enumerate(lines) if line.startswith(f"## {start}"))
        last = next(n for n, line in enumerate(lines) if n > first and line.startswith(f"## {end}")) if end \
            else len(lines) - 1
        printed.extend(lines[first:last + 1])
    return ranges, printed


def sections(lines):
    found, fenced = [], False
    for line in lines:  # examples are fenced and may have headings of their own
        fenced ^= line.startswith("```")
        if not fenced and line.startswith("## "):
            found.append(line[3:])
    return found


class BudgetTests(unittest.TestCase):
    def test_the_sed_ranges_print_the_formats_projections_and_retrieval(self):
        ranges, printed = core_slice()
        self.assertEqual(ranges, [("Entities", "The handoff"), ("Projections", "Writing"),
                                  ("Retrieval", "")])
        # Each range's end line prints too: the handoff's and Writing's headings, never their bodies.
        self.assertEqual(sections(printed), ["Entities", "Activity notes", "The handoff", "Projections",
                                             "Writing: Capture, Place, Validate", "Retrieval"])

    def test_the_slice_is_what_sed_prints(self):
        command = re.search(r"sed -n '([^']+)'", (SKILL / "SKILL.md").read_text())[1]
        printed = subprocess.run(["sed", "-n", command, str(CORE)], capture_output=True, text=True, check=True)
        self.assertEqual(printed.stdout.splitlines(), core_slice()[1])

    def test_the_load_is_within_3000_words(self):
        _, printed = core_slice()
        total = words((SKILL / "SKILL.md").read_text()) + words("\n".join(printed))
        self.assertLessEqual(total, 3000, f"{total} words")


if __name__ == "__main__":
    unittest.main()
