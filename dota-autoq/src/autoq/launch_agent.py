"""The daemon as a macOS LaunchAgent.

macOS drops an app behind a full-screen game to the lowest priority together with everything it
started, so a daemon started from such an app looks at the screen several times slower.
"""

import os
import plistlib
import subprocess
import sys
import time
from pathlib import Path

LABEL = "dev.autoq.daemon"
PLIST = Path.home() / "Library" / "LaunchAgents" / f"{LABEL}.plist"
EXIT_TIMEOUT_S = 60
"""A stopping daemon first cancels a running search."""
LOG = Path.home() / "Library" / "Logs" / "autoq" / "daemon.log"


def running_as_agent() -> bool:
    return os.environ.get("XPC_SERVICE_NAME") == LABEL


def plist(config: Path | None = None) -> bytes:
    """The LaunchAgent: started at login, at an app's normal priority, restarted after a crash."""
    command = [sys.executable, "-m", "autoq"]
    if config is not None:
        command += ["--config", str(config.expanduser().resolve())]
    return plistlib.dumps(
        {
            "Label": LABEL,
            "ProgramArguments": [*command, "daemon"],
            "ProcessType": "Interactive",
            "RunAtLoad": True,
            "KeepAlive": {"Crashed": True},
            "ExitTimeOut": EXIT_TIMEOUT_S,
            "StandardOutPath": str(LOG),
            "StandardErrorPath": str(LOG),
        }
    )


def install(config: Path | None = None) -> None:
    """Write the LaunchAgent and (re)start it; also picks up new code and new permissions."""
    LOG.parent.mkdir(parents=True, exist_ok=True)
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    PLIST.write_bytes(plist(config))
    _launchctl("bootout", f"{_domain()}/{LABEL}")
    for _ in range(2 * EXIT_TIMEOUT_S + 20):  # a bootout returns before the old daemon has gone
        started = _launchctl("bootstrap", _domain(), str(PLIST))
        if started.returncode == 0:
            return
        time.sleep(0.5)
    raise OSError(f"launchctl could not start {LABEL}: {started.stderr.strip()}")


def uninstall() -> None:
    _launchctl("bootout", f"{_domain()}/{LABEL}")
    PLIST.unlink(missing_ok=True)


def _domain() -> str:
    return f"gui/{os.getuid()}"


def _launchctl(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["launchctl", *args], capture_output=True, text=True, timeout=30)
