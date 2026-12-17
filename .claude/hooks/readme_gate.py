#!/usr/bin/env python3
"""PreToolUse on Bash: a `git push` waits until `/update-readme` has checked the README against the code."""

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DRIFT = ROOT / ".claude" / "skills" / "update-readme" / "drift.py"
PUSH = re.compile(r"(^|[\s;&|(])git(\s+-C\s+\S+)?\s+push\b")


def main() -> int:
    command = json.load(sys.stdin).get("tool_input", {}).get("command", "")
    if not PUSH.search(command):
        return 0
    done = subprocess.run([sys.executable, str(DRIFT), "gate"], capture_output=True, text=True, cwd=ROOT)
    if done.returncode == 0:
        return 0
    stale = done.stdout.strip() or done.stderr.strip()
    print(
        "Push blocked: the README has not been checked against these changes since the last stamp:\n"
        f"{stale}\n"
        "Run the update-readme skill (/update-readme) to bring README.md and README.ru.md up to date and "
        "stamp map.json, commit the README work and then map.json alone, and push again.",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
