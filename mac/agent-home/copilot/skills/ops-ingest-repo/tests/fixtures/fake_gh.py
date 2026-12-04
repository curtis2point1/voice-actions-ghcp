"""A stand-in for gh that answers from the recorded JSON beside it, never the network.

FAKE_GH names a folder holding map.json (the {{name}} placeholders' values: the test repo's commits) and,
optionally, fail.txt (exit 1 with its text on stderr) or pr-list.json (replacing the recorded list).
Each call's arguments are appended to calls.log there.
"""
import json
import os
import sys
from pathlib import Path

here = Path(__file__).parent
state = Path(os.environ["FAKE_GH"])
with open(state / "calls.log", "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\n")
if (state / "fail.txt").exists():
    sys.stderr.write((state / "fail.txt").read_text())
    sys.exit(1)
arguments = sys.argv[1:]
if arguments[:2] == ["pr", "list"]:
    name = "pr-list.json"
elif arguments[:2] == ["pr", "view"]:
    name = f"pr-view-{arguments[2]}.json"
else:
    sys.stderr.write("unknown command\n")
    sys.exit(2)
source = state / name if (state / name).exists() else here / name
text = source.read_text()
for key, value in json.loads((state / "map.json").read_text()).items():
    text = text.replace("{{" + key + "}}", value)
sys.stdout.write(text)
