"""The LaunchAgent the daemon runs as; launchctl itself is a live check."""

import plistlib
import sys
from pathlib import Path

import pytest

from autoq import launch_agent


def test_the_agent_runs_the_daemon_at_normal_priority_from_login() -> None:
    agent = plistlib.loads(launch_agent.plist())

    assert agent["ProgramArguments"] == [sys.executable, "-m", "autoq", "daemon"]
    assert (agent["ProcessType"], agent["RunAtLoad"]) == ("Interactive", True)


def test_the_agent_gets_the_config_as_an_absolute_path(tmp_path: Path) -> None:
    agent = plistlib.loads(launch_agent.plist(tmp_path / "config.toml"))

    config = str((tmp_path / "config.toml").resolve())
    assert agent["ProgramArguments"][3:] == ["--config", config, "daemon"]


@pytest.mark.parametrize(("name", "expected"), [("dev.autoq.daemon", True), ("other", False)])
def test_the_daemon_knows_whether_it_is_the_agent(
    monkeypatch: pytest.MonkeyPatch, name: str, expected: bool
) -> None:
    monkeypatch.setenv("XPC_SERVICE_NAME", name)

    assert launch_agent.running_as_agent() is expected
