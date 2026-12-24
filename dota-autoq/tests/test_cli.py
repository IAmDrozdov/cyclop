"""The acceptance path: `autoq daemon`, then `autoq start/status/stop`, as separate processes."""

import json
import os
import re
import socket
import subprocess
import sys
import time
from collections.abc import Iterator
from pathlib import Path

import pytest
from server import write_config

from autoq.perception.synthetic import TURBO_QUEUE_FLOW, write_frames

AUTOQ = str(Path(sys.executable).parent / "autoq")


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port: int = sock.getsockname()[1]
        return port


class Cli:
    def __init__(self, directory: Path) -> None:
        self.directory = directory
        self.env = {**os.environ, "AUTOQ_CONFIG": str(write_config(directory, port=free_port()))}

    def __call__(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [AUTOQ, *args],
            cwd=self.directory,
            env=self.env,
            capture_output=True,
            text=True,
            timeout=30,
        )

    def status(self) -> dict[str, object]:
        result = self("status", "--json")
        assert result.returncode == 0, result.stderr
        status: dict[str, object] = json.loads(result.stdout)
        return status

    def wait_for_state(self, state: str, timeout: float = 10.0) -> dict[str, object]:
        deadline = time.monotonic() + timeout
        while (status := self.status())["state"] != state:
            assert time.monotonic() < deadline, status
            time.sleep(0.05)
        return status


@pytest.fixture
def cli(tmp_path: Path) -> Cli:
    return Cli(tmp_path)


class DaemonProcess:
    def __init__(self, cli: Cli) -> None:
        self._process = subprocess.Popen(
            [AUTOQ, "daemon"],
            env=cli.env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        self._log: list[str] | None = None
        deadline = time.monotonic() + 20
        while cli("status").returncode != 0:
            if self._process.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("daemon did not answer:\n" + "\n".join(self.stop()))
            time.sleep(0.1)

    def stop(self) -> list[str]:
        """Stop the daemon (SIGTERM) and return its log lines."""
        if self._log is None:
            self._process.terminate()
            output, _ = self._process.communicate(timeout=15)
            self._log = output.splitlines()
        return self._log


@pytest.fixture
def daemon(cli: Cli) -> Iterator[DaemonProcess]:
    process = DaemonProcess(cli)
    yield process
    process.stop()


def test_start_reaches_queueing_and_stop_cancels_then_idles(
    cli: Cli, daemon: DaemonProcess
) -> None:
    write_frames(cli.directory / "frames", TURBO_QUEUE_FLOW)

    started = cli("start", "turbo", "--source", "replay:frames")

    assert started.returncode == 0, started.stderr
    status = cli.wait_for_state("queueing")
    session = status["session"]
    assert isinstance(session, dict) and session["preset"] == "turbo"
    assert session["source"] == f"replay:{cli.directory / 'frames'}"
    assert "queueing" in cli("status").stdout

    stopped = cli("stop")

    assert stopped.returncode == 0, stopped.stderr
    status = cli.status()
    session = status["session"]
    assert status["state"] == "idle"
    assert isinstance(session, dict) and session["outcome"] == "cancelled"


def test_a_second_start_is_refused(cli: Cli, daemon: DaemonProcess) -> None:
    write_frames(cli.directory / "frames", TURBO_QUEUE_FLOW)
    cli("start", "turbo", "--source", "replay:frames")

    again = cli("start", "turbo", "--source", "replay:frames")

    assert again.returncode == 1
    assert "already running" in again.stderr


def step(log_line: str) -> str:
    match = re.search(r"session=\w+ (.+?) at=", log_line)
    assert match, log_line
    return match.group(1)


def test_the_daemon_logs_every_transition_with_its_frame(cli: Cli, daemon: DaemonProcess) -> None:
    write_frames(cli.directory / "frames", TURBO_QUEUE_FLOW)
    cli("start", "turbo", "--source", "replay:frames")
    cli.wait_for_state("queueing")
    cli("stop")

    logged = [line for line in daemon.stop() if "transition session=" in line]

    assert [step(line) for line in logged] == [
        "idle -> ensure_client",
        "ensure_client -> start_search",
        "start_search -> queueing",
        "queueing -> cancelled",
        "cancelled -> idle",
    ]
    assert f"frame={cli.directory / 'frames' / '0002_main_menu.png'}" in logged[1]


def test_a_second_daemon_exits_without_touching_the_running_session(
    cli: Cli, daemon: DaemonProcess
) -> None:
    write_frames(cli.directory / "frames", TURBO_QUEUE_FLOW)
    cli("start", "turbo", "--source", "replay:frames")
    cli.wait_for_state("queueing")

    second = cli("daemon")

    assert second.returncode == 2
    assert "another daemon" in second.stderr
    status = cli.status()
    session = status["session"]
    assert status["state"] == "queueing"
    assert isinstance(session, dict) and session["outcome"] is None


def test_stop_without_a_session_explains_and_fails(cli: Cli, daemon: DaemonProcess) -> None:
    stopped = cli("stop")

    assert stopped.returncode == 1
    assert "no session is running" in stopped.stderr


def test_commands_explain_when_the_daemon_is_not_running(cli: Cli) -> None:
    result = cli("status")

    assert result.returncode == 2
    assert "autoq daemon" in result.stderr
